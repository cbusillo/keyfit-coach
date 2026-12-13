import CoreImage
import CoreMedia
import Foundation
import KeyFitKit
import MediaPipeTasksCommon
import MediaPipeTasksVision
import os

/// Runs the hand tracker on the latest frame only: a new frame goes in when the last result has come back, so
/// tracking never falls behind the camera. The tracker is MediaPipe, the same models as Core ML on the Neural Engine
/// (`NeuralHandTracker`), or both on the same frames, each reporting on its own. `submitIfIdle` is called only from
/// the capture queue.
final class HandTracker: @unchecked Sendable {
    struct Result: @unchecked Sendable {
        /// "mediaPipe" or "neural".
        var engine = "mediaPipe"
        /// The frame the hands were found in, kept so a preview picture can show exactly this frame.
        var pixels: CVPixelBuffer?
        var captureS: Double
        var wallMs: Double
        var trackMs: Double
        var delegate: String
        var thumb: ThumbPosture?
        var handScore: Double?
        var landmarks: [[Double]]?
        var hands: [TrackedHand] = []
    }

    private struct Pending: @unchecked Sendable {
        var pixels: CVPixelBuffer?
        var captureS: Double
        var wallMs: Double
        var submittedAt: Double
        var aspect: Double
        /// The crop the tracker saw, to map its landmarks back to the whole frame.
        var crop: [Double]?
    }

    private let landmarker: HandLandmarker?
    private let delegateName: String
    let engine: CaptureSettings.Engine
    private let neural: NeuralHandTracker?
    private let neuralQueue = DispatchQueue(label: "keyfit.neuralHands", qos: .userInitiated)
    private let neuralBusy = OSAllocatedUnfairLock(initialState: false)
    private let report: @Sendable (Result) -> Void
    private let pending = OSAllocatedUnfairLock<Pending?>(initialState: nil)
    private static let log = Logger(subsystem: "com.shinycomputers.keyfit.camera", category: "tracker")

    /// Keeping a tracked hand: how sure the model must be that a hand is still there, and that it is the same hand.
    private static let presenceConfidence: Float = 0.7
    private static let trackingConfidence: Float = 0.6

    let pickUp: Double
    /// The part of the frame to track, [x, y, width, height] in picture coordinates; nil for the whole frame. Set
    /// from the capture queue, read there in `submitIfIdle`.
    var crop: [Double]?
    /// Shrink what the tracker is given to this width; nil for the full resolution.
    var width: Double?
    private let cropContext = CIContext(options: [.useSoftwareRenderer: false])
    private var cropPool: CVPixelBufferPool?
    private var cropPoolSize = (0, 0)

    init(pickUp: Double, engine: CaptureSettings.Engine, finished: @escaping @Sendable (Result) -> Void) {
        self.pickUp = pickUp
        self.engine = engine
        report = finished
        neural = engine == .mediaPipe ? nil : Self.makeNeural(pickUp: pickUp)
        let slot = OSAllocatedUnfairLock<HandTracker?>(initialState: nil)
        let handler: HandLandmarkerOptions.LiveStreamResultHandler = { outcome, _ in
            slot.withLock { $0 }?.didFinish(try? outcome.get(), report: finished)
        }
        let modelPath = Bundle.main.path(forResource: "hand_landmarker", ofType: "task") ?? ""
        func make(_ delegate: Delegate) -> HandLandmarker? {
            let options = HandLandmarkerOptions(
                baseOptions: BaseOptions(modelAssetPath: modelPath, delegate: delegate),
                runningMode: .liveStream,
                numHands: 2,
                minHandDetectionConfidence: Float(pickUp),
                minHandPresenceConfidence: Self.presenceConfidence,
                minTrackingConfidence: Self.trackingConfidence,
                liveStreamResultHandler: handler
            )
            do {
                return try HandLandmarker(options: options)
            } catch {
                Self.log.error("hand landmarker on \(String(describing: delegate), privacy: .public): \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
        if engine == .neural {
            landmarker = nil
            delegateName = "neural engine"
        } else if let gpu = make(.gpu) {
            landmarker = gpu
            delegateName = "gpu"
        } else {
            landmarker = make(.cpu)
            delegateName = "cpu"
        }
        slot.withLock { $0 = self }
    }

    private static func makeNeural(pickUp: Double) -> NeuralHandTracker? {
        guard let detector = Bundle.main.url(forResource: "HandDetector", withExtension: "mlmodelc"),
              let landmarks = Bundle.main.url(forResource: "HandLandmarks", withExtension: "mlmodelc")
        else {
            log.error("the Core ML hand models are missing from the app")
            return nil
        }
        do {
            return try NeuralHandTracker(detector: detector, landmarks: landmarks, settings: .init(pickUp: pickUp))
        } catch {
            log.error("Core ML hand models: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// True when the frame went to the tracker.
    @discardableResult
    func submitIfIdle(_ sampleBuffer: CMSampleBuffer, captureS: Double) -> Bool {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return false }
        let mediaPipeIdle = landmarker == nil || pending.withLock { $0 == nil }
        let neuralIdle = neural == nil || !neuralBusy.withLock { $0 }
        guard mediaPipeIdle, neuralIdle, landmarker != nil || neural != nil else { return false }
        if let neural { submitNeural(neural, pixels: pixels, captureS: captureS) }
        guard let landmarker else { return true }
        let hostNow = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let next = Pending(
            pixels: pixels,
            captureS: captureS,
            wallMs: (Date().timeIntervalSince1970 - (hostNow - captureS)) * 1000,
            submittedAt: hostNow,
            aspect: Double(CVPixelBufferGetWidth(pixels)) / Double(CVPixelBufferGetHeight(pixels)),
            crop: crop
        )
        let accepted = pending.withLock { current -> Bool in
            guard current == nil else { return false }
            current = next
            return true
        }
        guard accepted else { return false }
        do {
            let image = try (next.crop != nil || width != nil ? cropped(pixels, to: next.crop ?? [0, 0, 1, 1]) : nil)
                .map { try MPImage(pixelBuffer: $0) } ?? MPImage(sampleBuffer: sampleBuffer)
            try landmarker.detectAsync(image: image, timestampInMilliseconds: Int(captureS * 1000))
        } catch {
            pending.withLock { $0 = nil }
            Self.log.error("detect failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
        return true
    }

    /// Tracks the whole frame on the Neural Engine, off the capture queue. The crop and width settings are
    /// MediaPipe's: this engine reads only the pixels it needs.
    private func submitNeural(_ neural: NeuralHandTracker, pixels: CVPixelBuffer, captureS: Double) {
        neuralBusy.withLock { $0 = true }
        let hostNow = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let wallMs = (Date().timeIntervalSince1970 - (hostNow - captureS)) * 1000
        nonisolated(unsafe) let frame = pixels
        neuralQueue.async { [self] in
            defer { neuralBusy.withLock { $0 = false } }
            let started = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            do {
                let found = try neural.track(frame)
                var reading = Result(
                    pixels: frame, captureS: captureS, wallMs: wallMs,
                    trackMs: (CMClockGetTime(CMClockGetHostTimeClock()).seconds - started) * 1000, delegate: "neural engine"
                )
                reading.engine = "neural"
                reading.hands = found.hands
                report(reading)
            } catch {
                Self.log.error("neural tracking failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// The crop as its own BGRA buffer, rendered on the GPU into a reused pool.
    private func cropped(_ pixels: CVPixelBuffer, to crop: [Double]) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
        let rect = CGRect(x: crop[0] * Double(width), y: crop[1] * Double(height), width: crop[2] * Double(width), height: crop[3] * Double(height))
            .integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard rect.width >= 16, rect.height >= 16 else { return nil }
        let shrink = min(1, (self.width ?? rect.width) / rect.width)
        let size = (Int((rect.width * shrink).rounded()), Int((rect.height * shrink).rounded()))
        if cropPool == nil || cropPoolSize != size {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: size.0, kCVPixelBufferHeightKey as String: size.1,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            ]
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &cropPool)
            cropPoolSize = size
        }
        var output: CVPixelBuffer?
        guard let pool = cropPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output) == kCVReturnSuccess, let output else { return nil }
        // Core Image's origin is the bottom left; picture coordinates start at the top.
        let flipped = CGRect(x: rect.minX, y: Double(height) - rect.maxY, width: rect.width, height: rect.height)
        let image = CIImage(cvPixelBuffer: pixels).cropped(to: flipped)
            .transformed(by: CGAffineTransform(translationX: -flipped.minX, y: -flipped.minY).concatenating(CGAffineTransform(scaleX: shrink, y: shrink)))
        cropContext.render(image, to: output)
        return output
    }

    private func didFinish(_ result: HandLandmarkerResult?, report: @Sendable (Result) -> Void) {
        guard let done = pending.withLock({ current -> Pending? in
            defer { current = nil }
            return current
        }) else { return }
        let trackMs = (CMClockGetTime(CMClockGetHostTimeClock()).seconds - done.submittedAt) * 1000
        var reading = Result(pixels: done.pixels, captureS: done.captureS, wallMs: done.wallMs, trackMs: trackMs, delegate: delegateName)
        if let result { reading.hands = Self.hands(in: result, crop: done.crop, aspect: done.aspect) }
        report(reading)
    }

    /// The hands in a landmarker result, in whole-frame picture coordinates.
    static func hands(in result: HandLandmarkerResult, crop: [Double]?, aspect: Double) -> [TrackedHand] {
        var hands: [TrackedHand] = []
        for (index, image) in result.landmarks.enumerated() where result.worldLandmarks.indices.contains(index) {
            // Back to whole-frame coordinates when the tracker saw a crop.
            let c = crop ?? [0, 0, 1, 1]
            let picture = image.map { Point3(x: c[0] + Double($0.x) * c[2], y: c[1] + Double($0.y) * c[3], z: Double($0.z)) }
            let metres = result.worldLandmarks[index].map { Point3(x: Double($0.x), y: Double($0.y), z: Double($0.z)) }
            let label = result.handedness.indices.contains(index) ? result.handedness[index].first : nil
            hands.append(TrackedHand(
                landmarks: picture.map { [($0.x * 10_000).rounded() / 10_000, ($0.y * 10_000).rounded() / 10_000] },
                thumb: thumbPosture(image: picture, world: metres, aspect: aspect),
                trackerLabel: label?.categoryName, trackerScore: label.map { Double($0.score) }
            ))
        }
        return hands
    }
}
