import Foundation
import IOKit.hid
import KeyFitKit

/// Reads the Thumb Fit's console (QMK's raw console interface) and hands on each whole line with the Mac time it
/// arrived. Plugging the keyboard in or out is noticed by itself. Runs on the main run loop; the console sends a few
/// lines a second, so that costs nothing.
@MainActor
final class KeyboardReader {
    static let vendorID = 0xCB00
    static let productID = 0x0001
    static let consoleUsagePage = 0xFF31

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var pending = Data()
    private(set) var connected = false
    var onLine: ((String, _ macMs: Double) -> Void)?
    var onConnection: ((Bool) -> Void)?

    func start() {
        let matching: [String: Any] = [
            kIOHIDVendorIDKey: Self.vendorID,
            kIOHIDProductIDKey: Self.productID,
            kIOHIDPrimaryUsagePageKey: Self.consoleUsagePage,
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, _ in
            guard let context else { return }
            MainActor.assumeIsolated { Unmanaged<KeyboardReader>.fromOpaque(context).takeUnretainedValue().changed(true) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, _ in
            guard let context else { return }
            MainActor.assumeIsolated { Unmanaged<KeyboardReader>.fromOpaque(context).takeUnretainedValue().changed(false) }
        }, context)
        IOHIDManagerRegisterInputReportCallback(manager, { context, _, _, _, _, report, length in
            guard let context else { return }
            let bytes = Data(bytes: report, count: length)
            MainActor.assumeIsolated { Unmanaged<KeyboardReader>.fromOpaque(context).takeUnretainedValue().received(bytes) }
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private func changed(_ connected: Bool) {
        self.connected = connected
        pending = Data()
        onConnection?(connected)
    }

    /// Each report is up to 64 bytes of text, padded with zeros; a line can span reports.
    private func received(_ report: Data) {
        let macMs = Date().timeIntervalSince1970 * 1000
        pending.append(report.prefix { $0 != 0 })
        while let newline = pending.firstIndex(of: 0x0A) {
            let line = String(decoding: pending[pending.startIndex ..< newline], as: UTF8.self)
            pending = Data(pending[pending.index(after: newline)...])
            onLine?(line.trimmingCharacters(in: .whitespaces), macMs)
        }
    }
}
