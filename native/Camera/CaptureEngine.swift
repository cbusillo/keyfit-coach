@preconcurrency import AVFoundation
import KeyFitKit
import UIKit

/// Owns the capture session. Everything here runs on `queue`; the screen gets copies through `onStats` and `onHand`.
final class CaptureEngine: NSObject, @unchecked Sendable {
    let session = AVCaptureSession()
    let readings = ReadingsFile()
    private let queue = DispatchQueue(label: "keyfit.capture")
    private let output = AVCaptureVideoDataOutput()
    private var device: AVCaptureDevice?
    private var settings = CaptureSettings()
    private var tracker: HandTracker?
    private var frames = FrameStats()
    private var tracked = FrameStats()
    private var withHand = FrameStats()
    private var frameCount = 0
    private var brightness: Double?
    private var lastStatsAt = 0.0
    private var lastTrackMs: Double?

    var onStats: (@Sendable (StatsRecord) -> Void)?
    /// The tracked hand's 21 points in picture coordinates after every tracked frame, nil when no hand was found.
    var onHand: (@Sendable ([[Double]]?) -> Void)?

    private static let brightnessEvery = 15
    private static let statsEverySeconds = 1.0
    private static let wantedWidth: Int32 = 1920

    static let discovery = AVCaptureDevice.DiscoverySession(
        deviceTypes: [
            .builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera,
            .builtInDualCamera, .builtInDualWideCamera, .builtInTripleCamera,
        ],
        mediaType: .video,
        position: .back
    )

    static func lens(of device: AVCaptureDevice) -> CaptureSettings.Lens? {
        switch device.deviceType {
        case .builtInWideAngleCamera: .wide
        case .builtInUltraWideCamera: .ultraWide
        case .builtInTelephotoCamera: .telephoto
        case .builtInDualCamera: .dual
        case .builtInDualWideCamera: .dualWide
        case .builtInTripleCamera: .triple
        default: nil
        }
    }

    func start(_ wanted: CaptureSettings, device: String, system: String, cameraAccess: String) {
        queue.async { [self] in
            if tracker == nil {
                writeInventory(device: device, system: system, cameraAccess: cameraAccess)
            }
            if tracker?.pickUp != wanted.pickUp {
                tracker = HandTracker(pickUp: wanted.pickUp) { [weak self] result in self?.trackerFinished(result) }
            }
            configure(wanted)
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [self] in session.stopRunning() }
    }

    func mark(label: String, point: CGPoint) {
        readings.write(MarkRecord(wallMs: Date().timeIntervalSince1970 * 1000, label: label, point: [point.x, point.y]), echo: true)
    }

    private func writeInventory(device: String, system: String, cameraAccess: String) {
        let lenses = Self.discovery.devices.compactMap { device -> LensRecord? in
            guard let lens = Self.lens(of: device) else { return nil }
            let formats = Set(device.formats.map(Self.describe)).sorted()
            return LensRecord(
                lens: lens.rawValue,
                name: device.localizedName,
                zoom: [Double(device.minAvailableVideoZoomFactor), Double(device.maxAvailableVideoZoomFactor)],
                formats: formats
            )
        }
        readings.write(InventoryRecord(device: device, system: system, cameraAccess: cameraAccess, lenses: lenses), echo: true)
    }

    static func describe(_ format: AVCaptureDevice.Format) -> String {
        let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let fps = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
        return "\(size.width)x\(size.height)@\(Int(fps))"
    }

    private func configure(_ wanted: CaptureSettings) {
        settings = wanted
        guard let chosen = Self.discovery.devices.first(where: { Self.lens(of: $0) == wanted.lens })
            ?? Self.discovery.devices.first
        else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .inputPriority
        if chosen != device {
            session.inputs.forEach(session.removeInput)
            guard let input = try? AVCaptureDeviceInput(device: chosen), session.canAddInput(input) else { return }
            session.addInput(input)
            device = chosen
        }
        if session.outputs.isEmpty {
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(output) { session.addOutput(output) }
        }
        apply(wanted, to: chosen)
        frames = FrameStats()
        tracked = FrameStats()
        withHand = FrameStats()
    }

    private func apply(_ wanted: CaptureSettings, to device: AVCaptureDevice) {
        guard (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        if let format = Self.bestFormat(of: device, framesPerSecond: wanted.framesPerSecond) {
            device.activeFormat = format
            let maxFps = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 30
            let fps = min(Double(wanted.framesPerSecond), maxFps)
            let duration = CMTime(value: 1, timescale: CMTimeScale(fps.rounded()))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
        }
        let zoom = min(max(wanted.zoom, Double(device.minAvailableVideoZoomFactor)), Double(device.maxAvailableVideoZoomFactor))
        device.videoZoomFactor = CGFloat(zoom)
        if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
        if let shutter = wanted.shutter, device.isExposureModeSupported(.custom) {
            let format = device.activeFormat
            let seconds = min(max(shutter, format.minExposureDuration.seconds), format.maxExposureDuration.seconds)
            let iso = wanted.iso.map { Float(min(max($0, Double(format.minISO)), Double(format.maxISO))) }
            device.setExposureModeCustom(
                duration: CMTime(seconds: seconds, preferredTimescale: 1_000_000),
                iso: iso ?? AVCaptureDevice.currentISO
            )
        } else if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
    }

    /// The largest format no wider than 1920 pixels that reaches the wanted frame rate, else the fastest one.
    static func bestFormat(of device: AVCaptureDevice, framesPerSecond: Int) -> AVCaptureDevice.Format? {
        let maxFps = { (format: AVCaptureDevice.Format) in format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0 }
        let width = { (format: AVCaptureDevice.Format) in CMVideoFormatDescriptionGetDimensions(format.formatDescription).width }
        let fastEnough = device.formats.filter { maxFps($0) >= Double(framesPerSecond) && width($0) <= wantedWidth }
        return fastEnough.max { width($0) < width($1) } ?? device.formats.max { maxFps($0) < maxFps($1) }
    }

    private func trackerFinished(_ result: HandTracker.Result) {
        queue.async { [self] in
            tracked.add(frameAt: result.captureS)
            if result.thumb != nil { withHand.add(frameAt: result.captureS) }
            lastTrackMs = result.trackMs
            let record = FrameRecord(
                captureS: result.captureS,
                wallMs: result.wallMs,
                trackMs: result.trackMs,
                exposureMs: (device?.exposureDuration.seconds ?? 0) * 1000,
                thumb: result.thumb,
                handScore: result.handScore,
                landmarks: result.landmarks
            )
            readings.write(record)
            onHand?(result.landmarks)
        }
    }

    private func writeStatsIfDue(now captureS: Double) {
        guard captureS - lastStatsAt >= Self.statsEverySeconds, let device else { return }
        lastStatsAt = captureS
        let record = StatsRecord(
            wallMs: Date().timeIntervalSince1970 * 1000,
            lens: Self.lens(of: device)?.rawValue ?? device.localizedName,
            format: Self.describe(device.activeFormat),
            requestedFps: settings.framesPerSecond,
            framesPerSecond: (frames.framesPerSecond * 10).rounded() / 10,
            gapJitterMs: (frames.gapJitter * 10_000).rounded() / 10,
            dropped: frames.dropped,
            exposureMs: (device.exposureDuration.seconds * 10_000).rounded() / 10,
            iso: Double(device.iso),
            zoom: Double(device.videoZoomFactor),
            brightness: brightness.map { ($0 * 10).rounded() / 10 },
            trackedPerSecond: (tracked.framesPerSecond * 10).rounded() / 10,
            handsPerSecond: (withHand.framesPerSecond * 10).rounded() / 10,
            pickUp: tracker?.pickUp,
            trackMs: lastTrackMs.map { ($0 * 10).rounded() / 10 }
        )
        readings.write(record, echo: true)
        onStats?(record)
    }
}

extension CaptureEngine: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let captureS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        frames.add(frameAt: captureS)
        frameCount += 1
        if frameCount % Self.brightnessEvery == 0, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) {
            brightness = Brightness.mean(of: pixels)
        }
        tracker?.submitIfIdle(sampleBuffer, captureS: captureS)
        writeStatsIfDue(now: captureS)
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        frames.addDrop()
    }
}
