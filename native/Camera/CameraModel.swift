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
        if settings.autostart { start() }
    }

    func start() {
        running = true
        Task {
            let granted = await AVCaptureDevice.requestAccess(for: .video)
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
