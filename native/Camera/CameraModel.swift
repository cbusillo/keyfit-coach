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
        UIDevice.current.isBatteryMonitoringEnabled = true
        Task { await reportPowerEvery30Seconds() }
    }

    /// The screen's brightness before dimming, restored when the camera stops.
    private var brightnessBeforeDim: CGFloat?
    private var lastCPU: (seconds: Double, at: Date)?

    private func reportPowerEvery30Seconds() async {
        while true {
            // Also while the camera is off, so cooling and charging can be watched between runs.
            reportDeviceState("power")
            try? await Task.sleep(for: .seconds(30))
        }
    }

    /// This process's CPU time, user and system, in seconds.
    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    /// Hides the preview and dims the screen while running with dimScreen; otherwise puts the screen back.
    func applyScreen() {
        guard let screen else { return }
        if running, settings.dimScreen {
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
            start()
        case .stop:
            stop()
        case let .pictures(on):
            engine.sendPictures(on)
        case let .watch(request):
            engine.watch(request)
        case let .trackWindow(window):
            engine.trackWindow(window)
        case .clock:
            break
        }
    }

    /// Tells the Mac what the camera is set to; called after every change, from either side.
    func reportCamera() {
        engine.outbox.send(.camera(CameraStatus(settings: settings, running: running)))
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
            keepScreenAwake()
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
        let power = power()
        record.batteryPercent = power.battery
        record.batteryState = power.state
        record.thermal = power.thermal
        record.lowPower = power.lowPower
        record.cpuPercent = power.cpu
        record.screenDimmed = power.dimmed
        engine.outbox.send(.state(record))
    }

    private func power() -> (battery: Double?, state: String, thermal: String, lowPower: Bool, cpu: Double?, dimmed: Bool) {
        let device = UIDevice.current
        let state = switch device.batteryState {
        case .charging: "charging"
        case .full: "full"
        case .unplugged: "unplugged"
        default: "unknown"
        }
        let thermal = switch ProcessInfo.processInfo.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
        let now = (seconds: Self.cpuSeconds(), at: Date())
        let cpu = lastCPU.map { (now.seconds - $0.seconds) / now.at.timeIntervalSince($0.at) * 100 }
        lastCPU = now
        return (device.batteryLevel >= 0 ? (Double(device.batteryLevel) * 1000).rounded() / 10 : nil, state, thermal,
                ProcessInfo.processInfo.isLowPowerModeEnabled, cpu.map { ($0 * 10).rounded() / 10 }, brightnessBeforeDim != nil)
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

    func start() {
        running = true
        applyScreen()
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            reportDeviceState("asking for camera access on the device")
        }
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

    func stop() {
        engine.stop()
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
