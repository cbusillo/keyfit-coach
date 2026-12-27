import CoreMedia
import Foundation
import KeyFitKit
import MediaPipeTasksVision
import os
import VideoToolbox

/// Keeps the last fraction of a second of frames, shrunk to `width`, and tracks every one of them around each key
/// press the Mac relays. Steady tracking can then run slowly to save power, while the moments that matter, the
/// presses, are still tracked at the full frame rate. `add` and `request` are called on the capture queue.
final class PressWindowTracker: @unchecked Sendable {
    private struct Buffered {
        var captureS: Double
        var wallMs: Double
        var pixels: CVPixelBuffer
    }

    private var ring: [Buffered] = []
    private var pending: [PressWindow] = []
    /// The newest frame already tracked for a window, so overlapping windows track each frame once.
    private var lastTrackedS = -Double.infinity
    private var keepSeconds = 0.5
    private let width: Int
    private var scaler: VTPixelTransferSession?
    private var pool: CVPixelBufferPool?
    private var poolSize = (0, 0)
    private let trackQueue = DispatchQueue(label: "keyfit.pressWindow", qos: .userInitiated)
    /// A landmarker in video mode: the window's frames go through in order, older than the live ones.
    private let landmarker: HandLandmarker?
    /// Or the same models on the Neural Engine, starting afresh for each window.
    private let neural: NeuralHandTracker?
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "keyfit", category: "pressWindow")
    let onFrame: @Sendable (FrameRecord) -> Void

    init(width: Double, pickUp: Double, engine: CaptureSettings.Engine, onFrame: @escaping @Sendable (FrameRecord) -> Void) {
        self.width = Int(width)
        self.onFrame = onFrame
        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &scaler)
        neural = engine == .neural ? Self.makeNeural(pickUp: pickUp) : nil
        let modelPath = Bundle.main.path(forResource: "hand_landmarker", ofType: "task") ?? ""
        func make(_ delegate: Delegate) -> HandLandmarker? {
            let options = HandLandmarkerOptions(
                baseOptions: BaseOptions(modelAssetPath: modelPath, delegate: delegate), runningMode: .video, numHands: 2,
                minHandDetectionConfidence: Float(pickUp), minHandPresenceConfidence: 0.7, minTrackingConfidence: 0.6,
                liveStreamResultHandler: nil
            )
            return try? HandLandmarker(options: options)
        }
        landmarker = engine == .neural ? nil : make(.gpu) ?? make(.cpu)
    }

    private static func makeNeural(pickUp: Double) -> NeuralHandTracker? {
        guard let detector = Bundle.main.url(forResource: "HandDetector", withExtension: "mlmodelc"),
              let landmarks = Bundle.main.url(forResource: "HandLandmarks", withExtension: "mlmodelc") else { return nil }
        return try? NeuralHandTracker(detector: detector, landmarks: landmarks, settings: .init(pickUp: pickUp))
    }

    /// Adds a frame to the buffer, drops frames too old for any window, and starts any window whose frames are all in.
    func add(_ pixels: CVPixelBuffer, captureS: Double, wallMs: Double) {
        guard let small = shrink(pixels) else { return }
        ring.append(Buffered(captureS: captureS, wallMs: wallMs, pixels: small))
        ring.removeAll { $0.captureS < captureS - keepSeconds }
        startDueWindows(newestWallMs: wallMs)
    }

    func request(_ window: PressWindow) {
        pending.append(window)
        keepSeconds = max(keepSeconds, (window.beforeMs + window.afterMs) / 1000 + 0.25)
    }

    private func startDueWindows(newestWallMs: Double) {
        let due = pending.filter { $0.wallMs + $0.afterMs <= newestWallMs }
        guard !due.isEmpty else { return }
        pending.removeAll { $0.wallMs + $0.afterMs <= newestWallMs }
        for window in due {
            let frames = ring.filter {
                $0.wallMs >= window.wallMs - window.beforeMs && $0.wallMs <= window.wallMs + window.afterMs && $0.captureS > lastTrackedS
            }
            guard let last = frames.last else { continue }
            lastTrackedS = last.captureS
            nonisolated(unsafe) let batch = frames
            let aspect = Double(CVPixelBufferGetWidth(frames[0].pixels)) / Double(CVPixelBufferGetHeight(frames[0].pixels))
            trackQueue.async { [self] in track(batch, label: window.label, aspect: aspect) }
        }
    }

    private func track(_ frames: [Buffered], label: String, aspect: Double) {
        if let neural {
            trackNeural(frames, label: label, with: neural)
            return
        }
        guard let landmarker else { return }
        for frame in frames {
            let started = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            do {
                let result = try landmarker.detect(videoFrame: try MPImage(pixelBuffer: frame.pixels), timestampInMilliseconds: Int(frame.captureS * 1000))
                var record = FrameRecord(
                    captureS: frame.captureS, wallMs: frame.wallMs,
                    trackMs: (CMClockGetTime(CMClockGetHostTimeClock()).seconds - started) * 1000,
                    exposureMs: 0, thumb: nil, handScore: nil, landmarks: nil,
                    hands: HandTracker.hands(in: result, crop: nil, aspect: aspect)
                )
                record.window = label
                record.aspect = Double(CVPixelBufferGetWidth(frame.pixels)) / Double(CVPixelBufferGetHeight(frame.pixels))
                onFrame(record)
            } catch {
                Self.log.error("window frame failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func trackNeural(_ frames: [Buffered], label: String, with neural: NeuralHandTracker) {
        neural.reset()
        for frame in frames {
            let started = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            do {
                var record = FrameRecord(
                    captureS: frame.captureS, wallMs: frame.wallMs, trackMs: 0, exposureMs: 0, thumb: nil, handScore: nil,
                    landmarks: nil, hands: try neural.track(frame.pixels).hands
                )
                record.trackMs = (CMClockGetTime(CMClockGetHostTimeClock()).seconds - started) * 1000
                record.window = label
                record.aspect = Double(CVPixelBufferGetWidth(frame.pixels)) / Double(CVPixelBufferGetHeight(frame.pixels))
                record.engine = "neural"
                onFrame(record)
            } catch {
                Self.log.error("window frame failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// The whole frame at `width`, same aspect, so landmarks are in the same picture coordinates as the full frame.
    private func shrink(_ pixels: CVPixelBuffer) -> CVPixelBuffer? {
        let fullWidth = CVPixelBufferGetWidth(pixels), fullHeight = CVPixelBufferGetHeight(pixels)
        let size = (min(width, fullWidth), Int((Double(min(width, fullWidth)) * Double(fullHeight) / Double(fullWidth)).rounded()))
        if pool == nil || poolSize != size {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: size.0, kCVPixelBufferHeightKey as String: size.1,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            ]
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
            poolSize = size
        }
        var output: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output) == kCVReturnSuccess, let output else { return nil }
        // The hardware scaler, so keeping the buffer costs the CPU and GPU nothing per frame.
        guard let scaler, VTPixelTransferSessionTransferImage(scaler, from: pixels, to: output) == noErr else { return nil }
        return output
    }
}
