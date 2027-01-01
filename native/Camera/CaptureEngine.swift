@preconcurrency import AVFoundation
import CoreImage
import KeyFitKit
import UIKit

/// Owns the capture session. Everything here runs on `queue`; the screen gets copies through `onStats` and `onHand`.
final class CaptureEngine: NSObject, @unchecked Sendable {
    let session = AVCaptureSession()
    let outbox = Outbox()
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
    private let audioOutput = AVCaptureAudioDataOutput()
    private var audioInput: AVCaptureDeviceInput?
    private var onsets = OnsetDetector()
    private let tilt = Tilt()
    private var onsetTimes = FrameStats()
    private var lastAudioS: Double?
    /// Live pictures for the Mac window: small JPEGs a few times a second, made off the capture queue.
    private var picturesOn = false
    private var lastPictureS = 0.0
    private let pictureQueue = DispatchQueue(label: "keyfit.pictures", qos: .utility)
    private let pictureContext = CIContext(options: [.useSoftwareRenderer: false])
    private static let pictureEverySeconds = 1.0 / 15

    var onStats: (@Sendable (StatsRecord) -> Void)?
    /// The tracked hand's 21 points in picture coordinates after every tracked frame, nil when no hand was found.
    var onHand: (@Sendable ([[Double]]?) -> Void)?

    private static let brightnessEvery = 15
    private static let sharpnessEvery = 30
    private var sharp: (full: Double, preview: Double, hand: Double?)?
    private var sharpInFlight = false
    private var picturesSent = FrameStats()
    private var lastSubmitS = -Double.infinity
    /// Press-window tracking, while a start asks for it.
    private var pressWindows: PressWindowTracker?
    private var pressWindowKey = ""

    func trackWindow(_ window: PressWindow) {
        queue.async { [self] in pressWindows?.request(window) }
    }
    private let sharpQueue = DispatchQueue(label: "keyfit.sharpness", qos: .utility)
    /// The last tracked hand's bounding box in picture coordinates, for its sharpness.
    private var lastHandBox: CGRect?
    private static let statsEverySeconds = 1.0
    private static let wantedWidth = 1920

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
            if tracker?.pickUp != wanted.pickUp || tracker?.engine != wanted.engine {
                tracker = HandTracker(pickUp: wanted.pickUp, engine: wanted.engine) { [weak self] result in self?.trackerFinished(result) }
            }
            tracker?.crop = wanted.trackCrop
            tracker?.width = wanted.trackWidth
            if let window = wanted.pressWindow, window.count == 2 {
                let key = "\(wanted.bufferWidth),\(wanted.pickUp),\(wanted.engine)"
                if pressWindows == nil || pressWindowKey != key {
                    let outbox = outbox
                    pressWindows = PressWindowTracker(width: wanted.bufferWidth, pickUp: wanted.pickUp, engine: wanted.engine) {
                        outbox.send(.frame($0))
                    }
                    pressWindowKey = key
                }
            } else {
                pressWindows = nil
            }
            configure(wanted)
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [self] in session.stopRunning() }
    }

    func mark(label: String, point: CGPoint) {
        outbox.send(.mark(MarkRecord(wallMs: Date().timeIntervalSince1970 * 1000, label: label, point: [point.x, point.y])))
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
        outbox.send(.inventory(InventoryRecord(device: device, system: system, cameraAccess: cameraAccess, lenses: lenses)))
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
            session.inputs.filter { $0 !== audioInput }.forEach(session.removeInput)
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
        configureSound(wanted.sound)
        apply(wanted, to: chosen)
        // The pixels themselves are turned, so the tracker, the pictures and every point are the right way up.
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(wanted.turned ? 180 : 0) {
            connection.videoRotationAngle = wanted.turned ? 180 : 0
        }
        frames = FrameStats()
        tracked = FrameStats()
        withHand = FrameStats()
    }

    /// The LED flicker test: mean colours in small regions every frame, and coarse grids while finding them.
    private var watching: WatchRequest?
    private var lastGridS = 0.0

    func watch(_ request: WatchRequest?) {
        queue.async { [self] in watching = request }
    }

    private func measure(_ pixels: CVPixelBuffer, captureS: Double) {
        guard let watching else { return }
        let hostNow = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let wallMs = (Date().timeIntervalSince1970 - (hostNow - captureS)) * 1000
        if !watching.regions.isEmpty, let values = Brightness.regions(watching.regions, in: pixels) {
            outbox.send(.regions(RegionSample(captureS: captureS, wallMs: wallMs, values: values)))
        }
        if let every = watching.gridEvery, captureS - lastGridS >= every, let rgb = Brightness.grid(of: pixels) {
            lastGridS = captureS
            outbox.send(.grid(ColorGrid(captureS: captureS, rgb: rgb)))
        }
    }

    func sendPictures(_ on: Bool) {
        queue.async { [self] in
            picturesOn = on
            if !on { flow.forget() }
        }
    }

    func pictureArrived(captureS: Double) {
        queue.async { [self] in flow.arrived(captureS: captureS, ms: Self.nowMs) }
    }

    private var flow = PictureFlow()
    private static var nowMs: Double { ProcessInfo.processInfo.systemUptime * 1000 }

    /// At most one picture in flight: a frame is skipped while the last one is still being made.
    private var pictureInFlight = false

    /// Makes a preview picture from the frame the tracker just finished, with that frame's hands: the drawing on the
    /// Mac then shows exactly what the tracker saw in that picture.
    private func sendPictureIfDue(_ result: HandTracker.Result) {
        guard picturesOn, !pictureInFlight, flow.isFree(ms: Self.nowMs), result.captureS - lastPictureS >= Self.pictureEverySeconds,
              let pixels = result.pixels
        else { return }
        lastPictureS = result.captureS
        pictureInFlight = true
        nonisolated(unsafe) let pixelBuffer = pixels
        let hands = result.hands
        let width = settings.previewWidth * flow.scale, quality = settings.previewQuality
        pictureQueue.async { [self] in
            let image = CIImage(cvPixelBuffer: pixelBuffer)
            let scale = width / image.extent.width
            let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let jpeg = pictureContext.jpegRepresentation(
                of: small, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: quality]
            )
            if let jpeg {
                // Said to be on its way before it is, so its arrival cannot come first.
                queue.sync {
                    picturesSent.add(frameAt: result.captureS)
                    flow.sent(captureS: result.captureS, ms: Self.nowMs)
                }
                outbox.send(.picture(CameraPicture(jpeg: jpeg, captureS: result.captureS, wallMs: result.wallMs, hands: hands, tilt: tilt.degrees)))
            }
            queue.async { [self] in pictureInFlight = false }
        }
    }

    /// The microphone joins the same capture session as the camera, so its samples share the video's clock. It is
    /// attached only while sound is asked for and the camera runs.
    private func configureSound(_ wanted: Bool) {
        if wanted, audioInput == nil, let microphone = AVCaptureDevice.default(for: .audio),
           let input = try? AVCaptureDeviceInput(device: microphone), session.canAddInput(input) {
            session.addInput(input)
            audioInput = input
            if !session.outputs.contains(audioOutput), session.canAddOutput(audioOutput) {
                audioOutput.setSampleBufferDelegate(self, queue: queue)
                session.addOutput(audioOutput)
            }
            onsets = OnsetDetector()
        } else if !wanted, let input = audioInput {
            session.removeInput(input)
            session.removeOutput(audioOutput)
            audioInput = nil
            lastAudioS = nil
        }
    }

    /// Finds onsets in one audio buffer and sends each as a time and a loudness; the samples go nowhere else.
    private func listen(to sampleBuffer: CMSampleBuffer) {
        guard let format = CMSampleBufferGetFormatDescription(sampleBuffer),
              let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee
        else { return }
        let startS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        lastAudioS = startS
        var samples: [Float] = []
        let channels = Int(max(1, description.mChannelsPerFrame))
        let isFloat = description.mFormatFlags & kAudioFormatFlagIsFloat != 0
        var blockBuffer: CMBlockBuffer?
        var list = AudioBufferList()
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: nil, bufferListOut: &list, bufferListSize: MemoryLayout<AudioBufferList>.size,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &blockBuffer
        ) == noErr, let data = list.mBuffers.mData else { return }
        let bytes = Int(list.mBuffers.mDataByteSize)
        if isFloat {
            let values = data.bindMemory(to: Float.self, capacity: bytes / 4)
            samples = stride(from: 0, to: bytes / 4, by: channels).map { values[$0] }
        } else {
            let values = data.bindMemory(to: Int16.self, capacity: bytes / 2)
            samples = stride(from: 0, to: bytes / 2, by: channels).map { Float(values[$0]) / 32768 }
        }
        let hostNow = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let wallNowMs = Date().timeIntervalSince1970 * 1000
        for onset in onsets.add(samples, startS: startS, sampleRate: description.mSampleRate) {
            onsetTimes.add(frameAt: onset.timeS)
            outbox.send(.sound(SoundOnset(
                captureS: onset.timeS, wallMs: wallNowMs - (hostNow - onset.timeS) * 1000,
                loudnessDb: (onset.loudnessDb * 10).rounded() / 10
            )))
        }
    }

    private func apply(_ wanted: CaptureSettings, to device: AVCaptureDevice) {
        guard (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        if let format = Self.bestFormat(of: device, for: wanted) {
            device.activeFormat = format
            let maxFps = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 30
            let fps = min(Double(wanted.framesPerSecond), maxFps)
            let duration = CMTime(value: 1, timescale: CMTimeScale(fps.rounded()))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
        }
        let zoom = min(max(wanted.zoom, Double(device.minAvailableVideoZoomFactor)), Double(device.maxAvailableVideoZoomFactor))
        device.videoZoomFactor = CGFloat(zoom)
        if let focus = wanted.focus, device.isLockingFocusWithCustomLensPositionSupported {
            device.setFocusModeLocked(lensPosition: Float(min(max(focus, 0), 1)))
        } else if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        }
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

    static func bestFormat(of device: AVCaptureDevice, for wanted: CaptureSettings) -> AVCaptureDevice.Format? {
        let formats = device.formats.map { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return CaptureSettings.Format(width: Int(size.width), height: Int(size.height), maxFps: format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0)
        }
        return wanted.pick(formats, width: wantedWidth).map { device.formats[$0] }
    }

    private func trackerFinished(_ result: HandTracker.Result) {
        queue.async { [self] in
            var record = FrameRecord(
                captureS: result.captureS,
                wallMs: result.wallMs,
                trackMs: result.trackMs,
                exposureMs: (device?.exposureDuration.seconds ?? 0) * 1000,
                thumb: nil,
                handScore: result.handScore,
                landmarks: nil,
                hands: result.hands
            )
            record.engine = result.engine
            record.aspect = result.pixels.map { Double(CVPixelBufferGetWidth($0)) / Double(CVPixelBufferGetHeight($0)) }
            outbox.send(.frame(record))
            // With both engines on the same frames, the counts, the drawing and the preview follow MediaPipe's.
            guard settings.engine != .both || result.engine == "mediaPipe" else { return }
            tracked.add(frameAt: result.captureS)
            if !result.hands.isEmpty { withHand.add(frameAt: result.captureS) }
            lastHandBox = result.hands.first.map { hand in
                let xs = hand.landmarks.map { $0[0] }, ys = hand.landmarks.map { $0[1] }
                return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            }
            lastTrackMs = result.trackMs
            onHand?(result.hands.first?.landmarks)
            sendPictureIfDue(result)
        }
    }

    private func writeStatsIfDue(now captureS: Double) {
        guard captureS - lastStatsAt >= Self.statsEverySeconds, let device else { return }
        lastStatsAt = captureS
        var record = StatsRecord(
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
        record.picturesPerSecond = picturesOn ? (picturesSent.framesPerSecond * 10).rounded() / 10 : 0
        record.focusMode = switch device.focusMode {
        case .locked: "locked"
        case .continuousAutoFocus: "continuous"
        default: "auto"
        }
        record.lensPosition = (Double(device.lensPosition) * 1000).rounded() / 1000
        record.minimumFocusMm = Double(device.minimumFocusDistance)
        if let sharp {
            record.sharpness = (sharp.full * 10).rounded() / 10
            record.sharpnessAtPreviewWidth = (sharp.preview * 10).rounded() / 10
            record.handSharpness = sharp.hand.map { ($0 * 10).rounded() / 10 }
        }
        if settings.sound {
            record.microphone = lastAudioS.map { captureS - $0 < 1 } ?? false
            record.onsetsPerSecond = onsetTimes.framesPerSecond
        }
        outbox.send(.stats(record))
        onStats?(record)
    }
}

extension CaptureEngine: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOutput {
            listen(to: sampleBuffer)
            return
        }
        let captureS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        frames.add(frameAt: captureS)
        frameCount += 1
        if frameCount % Self.brightnessEvery == 0, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) {
            brightness = Brightness.mean(of: pixels)
        }
        if settings.measureSharpness, frameCount % Self.sharpnessEvery == 0, !sharpInFlight, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) {
            // Off the capture queue: a full-resolution pass takes longer than a frame.
            sharpInFlight = true
            nonisolated(unsafe) let pixelBuffer = pixels
            let hand = lastHandBox, previewWidth = Int(settings.previewWidth)
            sharpQueue.async { [self] in
                let measured = Brightness.sharpness(of: pixelBuffer, previewWidth: previewWidth, hand: hand)
                queue.async { [self] in
                    sharp = measured
                    sharpInFlight = false
                }
            }
        }
        if watching != nil, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) {
            measure(pixels, captureS: captureS)
        }
        if let pressWindows, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let hostNow = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            pressWindows.add(pixels, captureS: captureS, wallMs: (Date().timeIntervalSince1970 - (hostNow - captureS)) * 1000)
        }
        // Steady tracking, at most trackRate frames a second.
        if settings.track, captureS - lastSubmitS >= 1 / (settings.trackRate ?? .infinity) - 0.001,
           tracker?.submitIfIdle(sampleBuffer, captureS: captureS) == true {
            lastSubmitS = captureS
        }
        writeStatsIfDue(now: captureS)
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        frames.addDrop()
    }
}

/// Audio buffers arrive through the same captureOutput method as video frames, which tells them apart.
extension CaptureEngine: AVCaptureAudioDataOutputSampleBufferDelegate {}
