import Foundation
import KeyFitKit
import UIKit

/// Battery, charging, heat, Low Power Mode and this app's CPU use since the last reading, put on a state record.
/// Shared by the device apps; each reads it every 30 seconds, so cooling and charging can be watched between runs.
@MainActor
struct DevicePower {
    private var lastCPU: (seconds: Double, at: Date)?

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
    }

    mutating func fill(_ record: inout DeviceStateRecord) {
        let device = UIDevice.current
        record.batteryPercent = device.batteryLevel >= 0 ? (Double(device.batteryLevel) * 1000).rounded() / 10 : nil
        record.batteryState = switch device.batteryState {
        case .charging: "charging"
        case .full: "full"
        case .unplugged: "unplugged"
        default: "unknown"
        }
        record.thermal = switch ProcessInfo.processInfo.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
        record.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let now = (seconds: Self.cpuSeconds(), at: Date())
        record.cpuPercent = lastCPU.map { ((now.seconds - $0.seconds) / now.at.timeIntervalSince($0.at) * 1000).rounded() / 10 }
        lastCPU = now
    }

    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }
}
