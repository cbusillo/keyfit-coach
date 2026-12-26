import AppKit
import Carbon.HIToolbox
import Foundation
import IOKit.hid
import KeyFitKit
import os

/// Why nothing is being recorded although recording is on.
enum TypingPause: String, Sendable {
    case secureInput = "a password box is open, or an app has secure typing on"
    case terminalPassword = "a terminal is asking for a password"
    case privateApp = "a password app is in front"
}

/// Hears every key on every keyboard, on a thread of its own: each key is judged the moment it goes down, however busy the
/// app is, so a password prompt cannot have closed again before it is looked for.
final class TypingTap: @unchecked Sendable {
    /// Apps that hold passwords. Terminals are not among them: most of the typing worth learning from happens there.
    static let privateApps: Set<String> = [
        "com.apple.Passwords", "com.apple.keychainaccess", "com.apple.SecurityAgent", "com.apple.loginwindow",
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
    ]

    private struct State {
        var app: String?
        var events: [TypingLog.Event] = []
        var pause: TypingPause?
        var stopped = false
        var deaf = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private var names: [IOHIDDevice: String] = [:]
    private var prompts = TerminalPrompts()
    /// Keys whose press was kept, per keyboard: only their release is kept too.
    private var held: [IOHIDDevice: Set<Int>] = [:]
    /// A key heard this late may have been typed into a password prompt that has closed again since.
    private static let lateMs = 250.0

    var app: String? {
        get { state.withLock { $0.app } }
        set { state.withLock { $0.app = newValue } }
    }
    var pause: TypingPause? { state.withLock { $0.pause } }
    /// macOS would not let it hear the keyboards.
    var deaf: Bool { state.withLock { $0.deaf } }

    /// Takes what has been typed since the last call.
    func drain() -> [TypingLog.Event] {
        state.withLock { state in
            defer { state.events = [] }
            return state.events
        }
    }

    func start() {
        let thread = Thread { [self] in listen() }
        thread.name = "keyfit.typing"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Nothing is taken from here on; the thread ends within a second.
    func stop() { state.withLock { $0.stopped = true } }

    private func listen() {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard] as CFDictionary)
        IOHIDManagerSetInputValueMatching(manager, [kIOHIDElementUsagePageKey: kHIDPage_KeyboardOrKeypad] as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(manager, { context, _, _, value in
            guard let context else { return }
            Unmanaged<TypingTap>.fromOpaque(context).takeUnretainedValue().heard(value)
        }, context)
        let loop = CFRunLoopGetCurrent()!
        IOHIDManagerScheduleWithRunLoop(manager, loop, CFRunLoopMode.defaultMode.rawValue)
        if IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) != kIOReturnSuccess { state.withLock { $0.deaf = true } }
        mark()
        // Also between keys, so the menu bar says at once that it has paused.
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent(), 1, 0, 0) { [self] _ in
            if state.withLock({ $0.stopped }) { CFRunLoopStop(CFRunLoopGetCurrent()) } else { _ = look() }
        }
        CFRunLoopAddTimer(loop, timer, .defaultMode)
        CFRunLoopRun()
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    /// Whether to keep quiet right now; a pause leaves one mark, so what follows it is not read as going on from before.
    private func look() -> TypingPause? {
        let app = app
        let pause: TypingPause? = IsSecureEventInputEnabled() ? .secureInput
            : app.map(Self.privateApps.contains) ?? false ? .privateApp
            : prompts.waiting() ? .terminalPassword : nil
        let began = state.withLock { state in
            defer { state.pause = pause }
            return pause != nil && state.pause == nil
        }
        if began { mark() }
        return pause
    }

    /// Leaves a mark in the log: what comes after does not go on from what came before.
    private func mark() {
        held = [:]
        state.withLock { $0.events.append(.init(ms: Date().timeIntervalSince1970 * 1000, keyboard: "", usage: nil, down: false)) }
    }

    private func heard(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value), usage = Int(IOHIDElementGetUsage(element))
        // Below 4 are error codes, and arrays report themselves as usage -1.
        guard (4 ... 0xE7).contains(usage) else { return }
        let down = IOHIDValueGetIntegerValue(value) != 0
        let device = IOHIDElementGetDevice(element)
        let ageMs = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e6 - Self.ms(IOHIDValueGetTimeStamp(value))
        if down {
            guard look() == nil else { return }
            guard ageMs < Self.lateMs else { return mark() }
            held[device, default: []].insert(usage)
        } else {
            guard held[device]?.remove(usage) != nil else { return }
        }
        let caps = CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift)
        let event = TypingLog.Event(ms: Date().timeIntervalSince1970 * 1000 - max(0, ageMs), keyboard: name(of: device), usage: usage, down: down, capsLock: caps, app: app)
        state.withLock { if !$0.stopped { $0.events.append(event) } }
    }

    private static let timebase: mach_timebase_info = {
        var info = mach_timebase_info()
        mach_timebase_info(&info)
        return info
    }()

    private static func ms(_ ticks: UInt64) -> Double { Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1e6 }

    private func name(of device: IOHIDDevice) -> String {
        if let name = names[device] { return name }
        // Every Logitech keyboard comes through a receiver that says only "USB Receiver".
        let logitech = IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? Int == 0x046D
        let name = logitech ? "Logi" : IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Keyboard"
        names[device] = name
        return name
    }
}
