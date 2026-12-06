import CoreMedia
import Foundation
import KeyFitKit
import MediaPipeTasksCommon
import MediaPipeTasksVision
import os

/// Runs MediaPipe's hand landmarker on the latest frame only: a new frame goes in when the last result has come back,
/// so tracking never falls behind the camera. `submitIfIdle` is called only from the capture queue.
final class HandTracker: @unchecked Sendable {
    struct Result: @unchecked Sendable {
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
    }

    private let landmarker: HandLandmarker?
    private let delegateName: String
    private let pending = OSAllocatedUnfairLock<Pending?>(initialState: nil)
    private static let log = Logger(subsystem: "com.shinycomputers.keyfit.camera", category: "tracker")

    /// Keeping a tracked hand: how sure the model must be that a hand is still there, and that it is the same hand.
    private static let presenceConfidence: Float = 0.7
    private static let trackingConfidence: Float = 0.6

    let pickUp: Double

    init(pickUp: Double, finished: @escaping @Sendable (Result) -> Void) {
        self.pickUp = pickUp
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
        if let gpu = make(.gpu) {
            landmarker = gpu
            delegateName = "gpu"
        } else {
            landmarker = make(.cpu)
            delegateName = "cpu"
        }
        slot.withLock { $0 = self }
    }

    func submitIfIdle(_ sampleBuffer: CMSampleBuffer, captureS: Double) {
        guard let landmarker, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let hostNow = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let next = Pending(
            pixels: pixels,
            captureS: captureS,
            wallMs: (Date().timeIntervalSince1970 - (hostNow - captureS)) * 1000,
            submittedAt: hostNow,
            aspect: Double(CVPixelBufferGetWidth(pixels)) / Double(CVPixelBufferGetHeight(pixels))
        )
        let accepted = pending.withLock { current -> Bool in
            guard current == nil else { return false }
            current = next
            return true
        }
        guard accepted else { return }
        do {
            let image = try MPImage(sampleBuffer: sampleBuffer)
            try landmarker.detectAsync(image: image, timestampInMilliseconds: Int(captureS * 1000))
        } catch {
            pending.withLock { $0 = nil }
            Self.log.error("detect failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func didFinish(_ result: HandLandmarkerResult?, report: @Sendable (Result) -> Void) {
        guard let done = pending.withLock({ current -> Pending? in
            defer { current = nil }
            return current
        }) else { return }
        let trackMs = (CMClockGetTime(CMClockGetHostTimeClock()).seconds - done.submittedAt) * 1000
        var reading = Result(pixels: done.pixels, captureS: done.captureS, wallMs: done.wallMs, trackMs: trackMs, delegate: delegateName)
        if let result {
            for (index, image) in result.landmarks.enumerated() where result.worldLandmarks.indices.contains(index) {
                let picture = image.map { Point3(x: Double($0.x), y: Double($0.y), z: Double($0.z)) }
                let metres = result.worldLandmarks[index].map { Point3(x: Double($0.x), y: Double($0.y), z: Double($0.z)) }
                let label = result.handedness.indices.contains(index) ? result.handedness[index].first : nil
                reading.hands.append(TrackedHand(
                    landmarks: picture.map { [($0.x * 10_000).rounded() / 10_000, ($0.y * 10_000).rounded() / 10_000] },
                    thumb: thumbPosture(image: picture, world: metres, aspect: done.aspect),
                    trackerLabel: label?.categoryName, trackerScore: label.map { Double($0.score) }
                ))
            }
        }
        report(reading)
    }
}
