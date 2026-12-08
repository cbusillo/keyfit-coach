import Foundation
import IOKit.hid
import KeyFitKit
import Observation

/// Holds the Thumb Fit's typing and pointer interfaces away from macOS while a test runs, so presses go only to the
/// test and no shortcut fires. The console interface, which carries the timing feed (KeyboardReader), and VIA's are
/// not matched and stay as they are. A seize ends when the app quits, so a crash cannot leave the keyboard held.
@MainActor @Observable
final class KeyboardHold {
    /// The keyboard's interfaces macOS types and points with: keyboard, mouse, system control and consumer keys.
    private static let usages: [(page: Int, usage: Int)] = [(0x01, 0x06), (0x01, 0x02), (0x01, 0x80), (0x0C, 0x01)]
    @ObservationIgnored private var manager: IOHIDManager?
    private(set) var held = false
    /// Why the last hold failed, in plain words; nil when holding worked or was never asked for.
    private(set) var problem: String?

    func hold() {
        guard !held else { return }
        guard IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted else {
            // Shows macOS's Input Monitoring prompt the first time; the grant takes effect after KeyFit reopens.
            IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            problem = "Keys still reach the Mac: on the Mac, switch on KeyFit in System Settings › Privacy & Security › Input Monitoring, then reopen KeyFit."
            return
        }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching = Self.usages.map { usage -> [String: Any] in
            [
                kIOHIDVendorIDKey: KeyboardReader.vendorID, kIOHIDProductIDKey: KeyboardReader.productID,
                kIOHIDPrimaryUsagePageKey: usage.page, kIOHIDPrimaryUsageKey: usage.usage,
            ]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matching as CFArray)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        guard result == kIOReturnSuccess else {
            problem = "Could not hold the keyboard from macOS (IOKit error \(String(format: "0x%08x", result))); keys still reach macOS."
            return
        }
        self.manager = manager
        held = true
        problem = nil
    }

    func release() {
        guard let manager else { return }
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = nil
        held = false
    }
}

extension Station {
    /// Holds the keyboard from macOS exactly while a thumb test is under way, and lets go when it stops or ends.
    func followKeyboardHold() {
        let running = withObservationTracking { thumbRun.map { $0.phase != .done } ?? false } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.followKeyboardHold() }
        }
        if running { keyboardHold.hold() } else { keyboardHold.release() }
        keysHeld = keyboardHold.held
        if let problem = keyboardHold.problem, running { notice = problem }
    }
}
