import AppKit
import IOKit.hid
import KeyFitKit
import SwiftUI

/// Reads key presses from Logitech keyboards (the Logi MX Mechanical's receiver) without taking them from macOS: the
/// keys still type as usual, and KeyFit only notes which key went down when. Runs only while a baseline runs.
@MainActor
final class OtherKeyboardReader {
    static let logitechVendorID = 0x046D

    private var manager: IOHIDManager?
    var onKey: ((_ usage: Int, _ pressed: Bool, _ macMs: Double, _ productID: Int) -> Void)?

    func start() {
        guard manager == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [
            kIOHIDVendorIDKey: Self.logitechVendorID, kIOHIDPrimaryUsagePageKey: 1, kIOHIDPrimaryUsageKey: 6,
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(manager, { context, _, _, value in
            guard let context else { return }
            let element = IOHIDValueGetElement(value)
            let page = Int(IOHIDElementGetUsagePage(element)), usage = Int(IOHIDElementGetUsage(element))
            // Keyboard keys only (page 7, a through right GUI), not the receiver's other reports.
            guard page == 0x07, (0x04 ... 0xE7).contains(usage) else { return }
            let pressed = IOHIDValueGetIntegerValue(value) != 0
            let macMs = OtherKeyboardReader.wallMs(machTime: IOHIDValueGetTimeStamp(value))
            let productID = IOHIDDeviceGetProperty(IOHIDElementGetDevice(element), kIOHIDProductIDKey as CFString) as? Int ?? 0
            MainActor.assumeIsolated {
                Unmanaged<OtherKeyboardReader>.fromOpaque(context).takeUnretainedValue().onKey?(usage, pressed, macMs, productID)
            }
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        // No seize: kIOHIDOptionsTypeNone leaves every key with macOS.
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager
    }

    func stop() {
        guard let manager else { return }
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = nil
    }

    /// The event's own time (mach ticks) on the wall clock, rather than when the callback ran.
    nonisolated static func wallMs(machTime: UInt64) -> Double {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        let ticksToMs = Double(base.numer) / Double(base.denom) / 1_000_000
        let ageMs = Double(mach_absolute_time() &- machTime) * ticksToMs
        return Date().timeIntervalSince1970 * 1000 - ageMs
    }
}

/// The typing baseline on the old keyboard (TypingBaseline in KeyFitKit): five minutes of the passage, typed into
/// KeyFit's window. Each Logitech key press goes into the session beside the headset's hands, and the score into
/// `baseline-runs.jsonl` in the sessions folder.
extension Station {
    /// keyfit://baseline/start, baseline/stop.
    func startBaseline() {
        guard baselineStartMs == nil, thumbRun == nil, !drilling else { return }
        if recorder == nil { startSession() }
        passageResult = nil
        lessonStep = ""
        baselineTyped = ""
        baselineElsewhere = false
        baselineCorrections = 0
        baselineKeys = 0
        baselineFirstKeyMs = nil
        baselineScore = nil
        let started = Self.nowMs
        baselineStartMs = started
        recorder?.note("baselineStart", ["minutes": TypingBaseline.minutes])
        otherKeyboard.onKey = { [weak self] usage, pressed, macMs, productID in
            self?.otherKey(usage: usage, pressed: pressed, macMs: macMs, productID: productID)
        }
        otherKeyboard.start()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(TypingBaseline.minutes * 60))
            if self?.baselineStartMs == started { self?.stopBaseline() }
        }
    }

    func stopBaseline() {
        guard baselineStartMs != nil else { return }
        otherKeyboard.stop()
        let minutes = baselineFirstKeyMs.map { (Self.nowMs - $0) / 60000 } ?? 0
        guard !baselineTyped.isEmpty else {
            baselineStartMs = nil
            return
        }
        let score = TypingBaseline.score(typed: baselineTyped, minutes: minutes, corrections: baselineCorrections)
        baselineScore = score
        baselineStartMs = nil
        guard let data = try? JSONEncoder().encode(score), var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        recorder?.note("baselineDone", fields)
        fields["session"] = recorder?.folder.lastPathComponent ?? NSNull()
        fields["at"] = ISO8601DateFormatter().string(from: Date())
        append(fields, to: "baseline-runs.jsonl")
    }

    /// For the headset, where the Mac's own screen is hard to read: the last words typed, then the score.
    var baselineStep: String {
        if baselineStartMs != nil {
            if baselineElsewhere { return "Your typing is going to another app. Click the text box in KeyFit on the Mac." }
            let last = baselineTyped.suffix(40)
            return last.isEmpty ? "Type this on the Logi, at your normal pace." : "You typed: …\(last)"
        }
        guard let score = baselineScore else { return "" }
        return String(format: "Logi test done: %.0f words a minute, %.0f%% right.", score.wordsPerMinute, score.accuracy * 100)
    }

    private func otherKey(usage: Int, pressed: Bool, macMs: Double, productID: Int) {
        guard baselineStartMs != nil else { return }
        // Keys typed into another app are not the test's, and are never recorded.
        baselineElsewhere = !NSApp.isActive
        guard !baselineElsewhere else { return }
        if pressed { baselineKeys += 1 }
        if pressed, baselineFirstKeyMs == nil { baselineFirstKeyMs = macMs }
        if pressed, usage == 0x2A { baselineCorrections += 1 }
        recorder?.note("otherKey", ["usage": usage, "pressed": pressed, "keyMacMs": macMs, "productID": productID])
    }
}

struct TypingBaselineView: View {
    @Bindable var station: Station
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Typing baseline").font(.headline)
                if station.baselineStartMs == nil {
                    Button("Start (5 minutes, on the Logi)") { station.startBaseline() }
                        .disabled(station.thumbRun != nil || station.drilling)
                } else {
                    Button("Stop") { station.stopBaseline() }
                    Text("Logi key presses seen: \(station.baselineKeys)").font(.body.monospacedDigit()).foregroundStyle(.secondary)
                }
                if let score = station.baselineScore {
                    Text(String(format: "%.0f words a minute, %.1f%% right, %d corrections",
                                score.wordsPerMinute, score.accuracy * 100, score.corrections))
                        .font(.body.monospacedDigit())
                }
            }
            if station.baselineStartMs != nil {
                Text("Type this on the Logi keyboard, at your normal pace. Don't go back to fix mistakes unless you would anyway.")
                    .foregroundStyle(.secondary)
                ScrollView { Text(TypingBaseline.passage).font(.title3).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(height: 140)
                TextEditor(text: $station.baselineTyped)
                    .font(.title3).frame(height: 140).focused($typing)
                    .onAppear { typing = true }
            }
        }
    }
}
