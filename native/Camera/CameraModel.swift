import AVFoundation
import Foundation
import KeyFitKit
import Observation
import UIKit

@MainActor @Observable
final class CameraModel {
    var settings: CaptureSettings
    var running = false
    var stats: StatsRecord?
    /// The latest tracked hand, nil when the last tracked frame had none.
    var hand: [[Double]]?
    var markLabel = "key"
    let engine = CaptureEngine()

    var availableLenses: [CaptureSettings.Lens] {
        CaptureEngine.discovery.devices.compactMap(CaptureEngine.lens(of:))
    }

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        settings = CaptureSettings(arguments: arguments)
        engine.onStats = { [weak self] stats in Task { @MainActor in self?.stats = stats } }
        engine.onHand = { [weak self] hand in Task { @MainActor in self?.hand = hand } }
        watchDeviceState()
        keepScreenAwake()
        reportDeviceState("launch")
        reportCamera()
        waitForKey()
        if settings.autostart { start() }
        Task { await reportPowerEvery30Seconds() }
        Task { await reportModelPlacement() }
    }

    /// The screen's brightness before dimming, restored when the camera stops.
    private var brightnessBeforeDim: CGFloat?
    private(set) var dimmed = false
    private var brightUntil = Date.distantPast
    private var leaving = false
    private var devicePower = DevicePower()

    /// Where this device runs each Core ML hand model, as a state line; sent at launch and again at every start,
    /// so a session recorded later still has it.
    private var modelPlacement: String?

    private func reportModelPlacement() async {
        var parts: [String] = []
        for name in ["HandDetector", "HandLandmarks"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "mlmodelc") else {
                parts.append("\(name) missing")
                continue
            }
            do {
                parts.append("\(name) \(try await ModelPlacement.of(url))")
            } catch {
                parts.append("\(name) unknown (\(error.localizedDescription))")
            }
        }
        modelPlacement = "hand models: " + parts.joined(separator: "; ")
        reportDeviceState(modelPlacement!)
    }

    private func reportPowerEvery30Seconds() async {
        while true {
            // Also while the camera is off, so cooling and charging can be watched between runs.
            reportDeviceState("power")
            try? await Task.sleep(for: .seconds(30))
        }
    }

    /// Touched, or just brought to the front: bright for half a minute.
    func brighten() {
        brightUntil = Date().addingTimeInterval(30)
        applyScreen()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(30.2))
            self?.applyScreen()
        }
    }

    /// The app has to stay in front with the screen on, which heats the device and drains it, so the screen goes dark by itself: while the
    /// camera runs unless the Mac is showing its picture, and while it waits. A touch brings it back for a while.
    func applyScreen() {
        guard let screen else { return }
        dimmed = !leaving && Date() >= brightUntil && (settings.dimScreen || !running)
        if dimmed {
            if brightnessBeforeDim == nil { brightnessBeforeDim = screen.brightness }
            screen.brightness = 0
        } else if let before = brightnessBeforeDim {
            screen.brightness = before
            brightnessBeforeDim = nil
        }
    }

    /// The Mac puts the key in Documents when it approves this device; until then, look for it every few seconds.
    private func waitForKey() {
        let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(LinkKey.fileName)
        guard let data = try? Data(contentsOf: file), let key = try? JSONDecoder().decode(LinkKey.self, from: data) else {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.waitForKey()
            }
            return
        }
        let device = UIDevice.current
        let link = DeviceLink(key: key) { [weak self] command in
            Task { @MainActor in self?.obey(command) }
        }
        let outbox = engine.outbox
        link.onEvent = { outbox.note("link: \($0)") }
        engine.outbox.send(.hello(DeviceHello(
            deviceID: key.deviceID, name: key.name, model: device.model, system: "\(device.systemName) \(device.systemVersion)"
        )))
        engine.outbox.attach(link)
    }

    private func obey(_ command: MacMessage) {
        switch command {
        case let .start(wanted):
            settings = wanted
            startedHere = false
            start()
        case .stop:
            stop()
        case let .pictureArrived(captureS): engine.pictureArrived(captureS: captureS)
        case let .pictures(on):
            engine.sendPictures(on)
        case let .watch(request):
            engine.watch(request)
        case let .trackWindow(window):
            engine.trackWindow(window)
        case .clock:
            break
        case .keyboard, .screen, .press, .seat:
            // The tutor's screen and presses are for the headset; a camera shows no tutor.
            break
        }
    }

    /// Tells the Mac what the camera is set to; called after every change, from either side.
    func reportCamera() {
        engine.outbox.send(.camera(CameraStatus(settings: settings, running: running, startedHere: startedHere)))
    }

    private func watchDeviceState() {
        let changes: [(Notification.Name, String)] = [
            (UIApplication.didBecomeActiveNotification, "became active"),
            (UIApplication.willResignActiveNotification, "resigning active"),
            (UIApplication.didEnterBackgroundNotification, "entered background"),
            (UIApplication.protectedDataDidBecomeAvailableNotification, "unlocked"),
            (UIApplication.protectedDataWillBecomeUnavailableNotification, "locking"),
            (AVCaptureSession.wasInterruptedNotification, "camera interrupted"),
            (AVCaptureSession.interruptionEndedNotification, "camera interruption ended"),
        ]
        for (name, reason) in changes {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.deviceStateChanged(name, reason: reason) }
            }
        }
    }

    private func deviceStateChanged(_ name: Notification.Name, reason: String) {
        if name == UIApplication.didBecomeActiveNotification {
            leaving = false
            keepScreenAwake()
            brighten()
        } else if name == UIApplication.willResignActiveNotification {
            // The brightness is the whole device's: give it back before another app is seen.
            leaving = true
            applyScreen()
        }
        reportDeviceState(reason)
    }

    /// iOS clears this whenever the app leaves the front, so it is set again each time the app becomes active.
    private func keepScreenAwake() {
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
    }

    func reportDeviceState(_ reason: String) {
        let application = UIApplication.shared
        let appState = switch application.applicationState {
        case .active: "active"
        case .inactive: "inactive"
        case .background: "background"
        @unknown default: "unknown"
        }
        let access = Self.describe(AVCaptureDevice.authorizationStatus(for: .video))
        var record = DeviceStateRecord(
            wallMs: Date().timeIntervalSince1970 * 1000,
            reason: reason,
            cameraAccess: access,
            microphoneAccess: Self.describe(AVCaptureDevice.authorizationStatus(for: .audio)),
            unlocked: application.isProtectedDataAvailable,
            appState: appState,
            running: running,
            screenAwake: application.isIdleTimerDisabled,
            screenBrightness: screen.map { Double($0.brightness) }
        )
        devicePower.fill(&record)
        record.screenDimmed = brightnessBeforeDim != nil
        engine.outbox.send(.state(record))
    }


    private static func describe(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: "authorized"
        case .denied: "denied"
        case .restricted: "restricted"
        case .notDetermined: "notDetermined"
        @unknown default: "unknown"
        }
    }

    /// Counts starts, so one that waited for a permission knows it is still wanted.
    private var starts = 0
    private var startedHere = false

    func start() {
        running = true
        if let modelPlacement { reportDeviceState(modelPlacement) }
        applyScreen()
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            reportDeviceState("asking for camera access on the device")
        }
        starts += 1
        let asked = starts
        Task {
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            reportDeviceState(granted ? "camera access granted" : "camera access refused")
            if settings.sound {
                if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                    reportDeviceState("asking for microphone access on the device")
                }
                let heard = await AVCaptureDevice.requestAccess(for: .audio)
                reportDeviceState(heard ? "microphone access granted" : "microphone access refused")
            }
            // Stopped, or started anew, while a permission was being asked for.
            guard running, asked == starts else { return }
            let device = UIDevice.current
            engine.start(
                settings,
                device: device.model,
                system: "\(device.systemName) \(device.systemVersion)",
                cameraAccess: granted ? "granted" : "denied"
            )
            reportCamera()
        }
    }

    /// The device's own button.
    func startHere() {
        startedHere = true
        start()
    }

    func stop() {
        engine.stop()
        startedHere = false
        running = false
        applyScreen()
        reportCamera()
    }

    func apply() {
        if running { start() } else { reportCamera() }
    }

    var status: String {
        guard running else { return "Camera off." }
        guard let stats else { return "Starting…" }
        if stats.brightness == 0 {
            return "Camera blocked: only black arrives, probably because of remote view or iPhone Mirroring. End it; the picture comes back by itself."
        }
        let tracking = stats.trackMs.map { String(format: ", tracking %.0f ms a frame", $0) } ?? ""
        return String(
            format: "%@ %@: %.1f fps (asked %d), %d dropped, jitter %.1f ms, shutter %.2f ms, ISO %.0f, zoom %.1f, tracked %.1f a second%@",
            stats.lens, stats.format, stats.framesPerSecond, stats.requestedFps, stats.dropped, stats.gapJitterMs,
            stats.exposureMs, stats.iso, stats.zoom, stats.trackedPerSecond, tracking
        )
    }
}
