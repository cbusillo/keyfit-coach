import AVFoundation
import Foundation
import Observation
import UIKit

@MainActor @Observable
final class CameraModel {
    var settings: CaptureSettings
    var running = false
    var stats: StatsRecord?
    var tip: [Double]?
    var markLabel = "key"
    let engine = CaptureEngine()

    var availableLenses: [CaptureSettings.Lens] {
        CaptureEngine.discovery.devices.compactMap(CaptureEngine.lens(of:))
    }

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        settings = CaptureSettings(arguments: arguments)
        engine.onStats = { [weak self] stats in Task { @MainActor in self?.stats = stats } }
        engine.onTip = { [weak self] tip in Task { @MainActor in self?.tip = tip } }
        watchDeviceState()
        reportDeviceState("launch")
        if settings.autostart { start() }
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
                MainActor.assumeIsolated { self?.reportDeviceState(reason) }
            }
        }
    }

    func reportDeviceState(_ reason: String) {
        let application = UIApplication.shared
        let appState = switch application.applicationState {
        case .active: "active"
        case .inactive: "inactive"
        case .background: "background"
        @unknown default: "unknown"
        }
        let access = switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: "authorized"
        case .denied: "denied"
        case .restricted: "restricted"
        case .notDetermined: "notDetermined"
        @unknown default: "unknown"
        }
        engine.readings.write(
            DeviceStateRecord(
                wallMs: Date().timeIntervalSince1970 * 1000,
                reason: reason,
                cameraAccess: access,
                unlocked: application.isProtectedDataAvailable,
                appState: appState,
                running: running
            ),
            echo: true
        )
    }

    func start() {
        running = true
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            reportDeviceState("asking for camera access on the device")
        }
        Task {
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            reportDeviceState(granted ? "camera access granted" : "camera access refused")
            let device = UIDevice.current
            engine.start(
                settings,
                device: device.model,
                system: "\(device.systemName) \(device.systemVersion)",
                cameraAccess: granted ? "granted" : "denied"
            )
        }
    }

    func stop() {
        engine.stop()
        running = false
    }

    func apply() {
        if running { start() }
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
