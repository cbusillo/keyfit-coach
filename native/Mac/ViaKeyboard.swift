import Foundation
import IOKit.hid
import KeyFitKit

/// Talks VIA to the Thumb Fit over its raw HID interface (usage page 0xFF60): 32-byte requests, each answered by a
/// 32-byte report that echoes the command. Each call opens the keyboard, runs its requests on the calling thread's run
/// loop, and closes it again, so nothing here stays open between reads. Call it off the main thread.
enum ViaKeyboard {
    static let vendorID = 0xCB00
    static let productID = 0x0001
    static let usagePage = 0xFF60
    static let reportSize = 32

    enum Command: UInt8 {
        case protocolVersion = 0x01
        case setKeycode = 0x05
        case layerCount = 0x11
        case keymapBuffer = 0x12
        /// Ours, in the firmware's keymap.c: set up to 7 LEDs, [0x60, count, (index, r, g, b) x count].
        case setLEDs = 0x60
        case ledsOff = 0x61
        /// [0x64, 1] practice mode on, repeated at least every 2 s; [0x64, 0] off. Replies [0x64, mode now].
        case practice = 0x64
        /// Both halves: what they run and hold; set the speeds and the left ball's trial; copy the keymap across; and [0x68, "UP"]
        /// into flashing mode (the firmware's keymap.c has each answer).
        case status = 0x65
        case speeds = 0x66
        case copyKeymap = 0x67
        case update = 0x68
        /// VIA's answer to a command the firmware does not know.
        case unhandled = 0xFF
    }

    static let ledsPerRequest = 7

    /// Sets LED colors; throws `noLEDCommand` on firmware without the LED command.
    static func setLEDs(_ leds: [(index: Int, red: UInt8, green: UInt8, blue: UInt8)], allOffFirst: Bool = false) throws {
        try session { send in
            if allOffFirst { try check(send([Command.ledsOff.rawValue])) }
            for start in stride(from: 0, to: leds.count, by: ledsPerRequest) {
                let batch = leds[start ..< min(start + ledsPerRequest, leds.count)]
                try check(send([Command.setLEDs.rawValue, UInt8(batch.count)] + batch.flatMap { [UInt8($0.index), $0.red, $0.green, $0.blue] }))
            }
        }
    }

    /// Turns the keyboard's practice mode on or off and returns whether it is on now.
    static func practice(_ on: Bool) throws -> Bool {
        try session { send in
            let reply = try send([Command.practice.rawValue, on ? 1 : 0])
            if reply.first == Command.unhandled.rawValue { throw noPracticeCommand }
            return reply[1] == 1
        }
    }

    /// nil when the firmware is from before it could say.
    static func halves() throws -> Halves? {
        try session { send in
            let reply = try send([Command.status.rawValue])
            return reply.first == Command.status.rawValue ? Halves(reply) : nil
        }
    }

    static func setSpeeds(pointer: Int, scroll: Int, leftBallScrolls: Bool) throws {
        try session { send in
            _ = try send([Command.speeds.rawValue, UInt8(pointer >> 8 & 0xFF), UInt8(pointer & 0xFF), UInt8(scroll >> 8 & 0x7F), UInt8(scroll & 0xFF), leftBallScrolls ? 1 : 0])
        }
    }

    /// Starts copying this half's keymap and speeds to the other one; `halves` says how far it has got. Only while `side` still
    /// has the cable: it may have been moved since the person was shown the button.
    static func copyToOtherHalf(from side: HandSides.Side) throws {
        try session { send in
            try check(side, send)
            _ = try send([Command.copyKeymap.rawValue])
        }
    }

    /// Into flashing mode: the keyboard goes away and a drive appears in its place. Only while `side` still has the cable, since
    /// the firmware ready for it is that half's.
    static func startUpdate(of side: HandSides.Side) throws {
        try session { send in
            try check(side, send)
            guard try send([Command.update.rawValue] + Array("UP".utf8))[1] == 1 else { throw Failure(description: "the keyboard would not go into flashing mode; is a drill running?") }
        }
    }

    private static func check(_ side: HandSides.Side, _ send: ([UInt8]) throws -> [UInt8]) throws {
        guard Halves(try send([Command.status.rawValue]))?.side == side else { throw Failure(description: "the cable is no longer in the \(side.rawValue) half") }
    }

    static let noPracticeCommand = Failure(description: "the keyboard's firmware has no practice mode yet; it needs the practice-mode firmware flashed")

    static let noLEDCommand = Failure(description: "the keyboard's firmware has no LED command yet; it needs the LED firmware flashed")

    private static func check(_ reply: [UInt8]) throws {
        if reply.first == Command.unhandled.rawValue { throw noLEDCommand }
    }

    struct Failure: Error, CustomStringConvertible {
        var description: String
    }

    /// Every layer of the keymap stored on the keyboard, `[layer][row][col]`.
    static func readKeymap(rows: Int, cols: Int) throws -> [[[UInt16]]] {
        try session { send in
            let layers = Int(try send([Command.layerCount.rawValue])[1])
            let total = layers * rows * cols * 2
            var bytes: [UInt8] = []
            let chunk = 28
            while bytes.count < total {
                let offset = bytes.count, size = min(chunk, total - offset)
                let reply = try send([Command.keymapBuffer.rawValue, UInt8(offset >> 8), UInt8(offset & 0xFF), UInt8(size)])
                bytes += reply[4 ..< 4 + size]
            }
            return (0 ..< layers).map { layer in
                (0 ..< rows).map { row in
                    (0 ..< cols).map { col in
                        let at = ((layer * rows + row) * cols + col) * 2
                        return UInt16(bytes[at]) << 8 | UInt16(bytes[at + 1])
                    }
                }
            }
        }
    }

    /// Writes each key, then nothing else; the caller reads the keymap back to check.
    static func write(_ keys: [(layer: Int, row: Int, col: Int, code: UInt16)]) throws {
        try session { send in
            for key in keys {
                _ = try send([
                    Command.setKeycode.rawValue, UInt8(key.layer), UInt8(key.row), UInt8(key.col),
                    UInt8(key.code >> 8), UInt8(key.code & 0xFF),
                ])
            }
        }
    }

    private final class Inbox {
        var reply: [UInt8]?
        /// IOKit writes each report here, so it must outlive the session.
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: ViaKeyboard.reportSize)
        deinit { buffer.deallocate() }
    }

    /// The keyboard's answers go to everyone who has it open, so two sessions at once take each other's: two keymap reads together came
    /// out shifted by a request, and looked like 190 changed keys.
    private static let oneAtATime = NSLock()

    private static func session<T>(_ body: (_ send: ([UInt8]) throws -> [UInt8]) throws -> T) throws -> T {
        oneAtATime.lock()
        defer { oneAtATime.unlock() }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [
            kIOHIDVendorIDKey: vendorID, kIOHIDProductIDKey: productID, kIOHIDPrimaryUsagePageKey: usagePage,
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>, let device = devices.first else {
            throw Failure(description: "the keyboard's VIA interface was not found; is the keyboard plugged in?")
        }
        guard IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
            throw Failure(description: "could not open the keyboard's VIA interface")
        }
        defer { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }
        let inbox = Inbox()
        let mode = CFRunLoopMode("keyfit.via" as CFString)
        let context = Unmanaged.passUnretained(inbox).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, inbox.buffer, reportSize, { context, _, _, _, _, report, length in
            guard let context else { return }
            let inbox = Unmanaged<Inbox>.fromOpaque(context).takeUnretainedValue()
            inbox.reply = Array(UnsafeBufferPointer(start: report, count: length))
        }, context)
        defer { withExtendedLifetime(inbox) {} }
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), mode.rawValue)
        defer { IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetCurrent(), mode.rawValue) }

        func send(_ request: [UInt8]) throws -> [UInt8] {
            var report = request + [UInt8](repeating: 0, count: reportSize - request.count)
            inbox.reply = nil
            let sent = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, &report, report.count)
            guard sent == kIOReturnSuccess else { throw Failure(description: "the keyboard refused a VIA request (\(sent))") }
            let deadline = Date().addingTimeInterval(1)
            while Date() < deadline {
                CFRunLoopRunInMode(mode, 0.01, true)
                if let reply = inbox.reply, reply.first == request.first || reply.first == Command.unhandled.rawValue { return reply }
            }
            throw Failure(description: "the keyboard did not answer a VIA request within a second")
        }
        return try body(send)
    }
}
