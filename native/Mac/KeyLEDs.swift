import AppKit
import Foundation
import KeyFitKit
import Observation

/// Sends LED colors to the keyboard off the main thread. Only the latest wanted state matters: while one send runs,
/// newer wishes replace older ones, and the next send carries only what changed since the last one reached the keyboard.
final class LEDSender: @unchecked Sendable {
    typealias Color = (red: UInt8, green: UInt8, blue: UInt8)
    private let queue = DispatchQueue(label: "keyfit.leds")
    private let lock = NSLock()
    private var wanted: [Int: Color] = [:]
    private var sent: [Int: Color]?
    private var busy = false
    private var refused = false
    var onResult: (@Sendable (String) -> Void)?

    static let count = 98
    func want(_ colors: [Int: Color]) {
        let colors = LEDBudget.capped(colors)
        let start = lock.withLock { () -> Bool in
            wanted = colors
            guard !busy, !refused else { return false }
            busy = true
            return true
        }
        if start { queue.async { [self] in drain() } }
    }

    /// After a flash, try again even if the old firmware refused.
    func reset() {
        lock.withLock {
            refused = false
            sent = nil
        }
    }

    private func drain() {
        while true {
            let (changes, first, target) = lock.withLock { () -> ([(index: Int, red: UInt8, green: UInt8, blue: UInt8)], Bool, [Int: Color]) in
                let target = wanted
                let previous = sent ?? [:]
                var changes: [(index: Int, red: UInt8, green: UInt8, blue: UInt8)] = []
                for index in 0 ..< Self.count {
                    let want = target[index] ?? (0, 0, 0), had = previous[index] ?? (0, 0, 0)
                    if sent == nil ? want != (0, 0, 0) : want != had { changes.append((index, want.0, want.1, want.2)) }
                }
                return (changes, sent == nil, target)
            }
            if changes.isEmpty, !first {
                lock.withLock { busy = false }
                return
            }
            do {
                try ViaKeyboard.setLEDs(changes, allOffFirst: first)
                lock.withLock { sent = target }
                if first { onResult?("The keyboard's LEDs follow the screen.") }
            } catch {
                lock.withLock {
                    busy = false
                    refused = true
                }
                onResult?("\(error)")
                return
            }
        }
    }
}

/// The mapping run: one LED at a time glows, and the key pressed under it names its position. The Mac app holds the
/// keyboard focus and swallows key events meanwhile, so the presses type nothing anywhere.
@MainActor @Observable
final class LEDMapping {
    /// The LED indexes this run lights, in order: every LED for a full run, or a few probes per half.
    let indices: [Int]
    private var position = 0
    var index: Int { indices.indices.contains(position) ? indices[position] : indices.last ?? 0 }
    /// How far through the run, for the screen.
    var step: Int { position + 1 }
    private(set) var found: [String: Int] = [:]
    /// Every light and every press, in order, so a run that goes wrong can be read afterwards.
    private(set) var events: [[String: Any]] = []
    private(set) var lastPress = ""
    private(set) var finished = false
    private var deadline = Date.distantFuture
    private var monitor: Any?

    static let waitSeconds = 3.0
    /// Bright white for the one LED being mapped: 40 of 255 was too dim to see under the caps (December 6). One LED
    /// at 600 of the 1,500 budget stays well within what the USB half can power.
    static let glow: LEDSender.Color = (200, 200, 200)

    init(indices: [Int] = Array(0 ..< LEDSender.count)) {
        self.indices = indices
    }

    /// "36-48,91-97" as LED indexes.
    static func parse(_ list: String) -> [Int] {
        list.split(separator: ",").flatMap { part -> [Int] in
            let ends = part.split(separator: "-").compactMap { Int($0) }
            if ends.count == 2, ends[0] <= ends[1] { return Array(ends[0] ... ends[1]) }
            return ends.count == 1 ? ends : []
        }.filter { (0 ..< LEDSender.count).contains($0) }
    }

    /// A run over some LEDs only, which updates the existing map instead of replacing it.
    var partial: Bool { indices.count < LEDSender.count && Set(indices) != Set(LEDChain.probes + LEDChain.probes.map { $0 + 49 }) }

    func start(_ station: Station) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { _ in nil }
        NSApp.activate(ignoringOtherApps: true)
        light(station)
        Task { @MainActor [weak self, weak station] in
            while let self, let station, !self.finished {
                try? await Task.sleep(for: .milliseconds(100))
                if Date() > self.deadline { self.advance(station) }
            }
        }
    }

    func pressed(_ key: String) {
        guard !finished, position < indices.count else { return }
        found[key] = index
        lastPress = key
        events.append(["kind": "press", "led": index, "key": key, "macMs": Date().timeIntervalSince1970 * 1000])
        deadline = .distantPast // advance on the next tick
    }

    func stop(_ station: Station) {
        finished = true
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        station.logMapping(events, found: found, quick: indices.count < LEDSender.count)
        if partial {
            station.mergeMapping(found, retried: indices)
        } else {
            station.finishMapping(found, quick: indices.count < LEDSender.count)
        }
    }

    private func light(_ station: Station) {
        events.append([
            "kind": "light", "led": index, "color": [Self.glow.red, Self.glow.green, Self.glow.blue],
            "macMs": Date().timeIntervalSince1970 * 1000,
        ])
        station.ledSender.want([index: Self.glow])
        deadline = Date().addingTimeInterval(Self.waitSeconds)
    }

    private func advance(_ station: Station) {
        position += 1
        if position >= indices.count {
            stop(station)
        } else {
            light(station)
        }
    }
}

extension Station {
    static let ledColors: [String: LEDSender.Color] = ["target": (60, 25, 0), "pressed": (0, 60, 0)]
    /// A soft whole-board tint per layer; none on the base layer.
    static let layerTints: [Int: LEDSender.Color] = [1: (0, 0, 10), 2: (0, 10, 0), 3: (8, 0, 8)]

    /// What the LEDs should show now: the targets orange, held keys green, the rest tinted by layer.
    /// Without a map there is nothing to mirror, so the LEDs are left as they are: clearing them here once wiped a
    /// lighting test the moment the screen changed.
    func updateLEDs() {
        guard mapping == nil, ledWatch == nil, !ledMap.isEmpty else { return }
        guard ledsOn else {
            ledSender.want([:])
            return
        }
        var colors: [Int: LEDSender.Color] = [:]
        let tint = Self.layerTints[currentLayer]
        for (key, index) in ledMap {
            if targets.contains(key) {
                colors[index] = Self.ledColors["target"]
            } else if pressedKeys.contains(key) {
                colors[index] = Self.ledColors["pressed"]
            } else if let tint {
                colors[index] = tint
            }
        }
        ledSender.want(colors)
    }

    private var ledMapURLs: [URL] {
        [firmwareRepository?.appendingPathComponent("firmware/leds.json"), sessionsRoot.appendingPathComponent("leds.json")].compactMap { $0 }
    }

    func loadLEDMap() {
        ledSender.onResult = { [weak self] note in Task { @MainActor in self?.ledNote = note } }
        for url in ledMapURLs {
            if let data = try? Data(contentsOf: url), let map = try? JSONDecoder().decode([String: Int].self, from: data) {
                ledMap = map
                ledNote = "\(map.count) keys have a mapped LED."
                updateLEDs()
                return
            }
        }
        ledNote = "No LED map yet: run the mapping."
    }

    /// The quick run: a few probe LEDs per half, from which the whole chain is solved (`LEDChain`).
    func startQuickMapping() {
        ledSender.reset()
        let run = LEDMapping(indices: LEDChain.probes + LEDChain.probes.map { $0 + LEDChain.perHalf * LEDChain.perHalf })
        mapping = run
        run.start(self)
    }

    func startMapping(indices: [Int] = Array(0 ..< LEDSender.count)) {
        ledSender.reset()
        let run = LEDMapping(indices: indices)
        mapping = run
        run.start(self)
    }

    func finishMapping(_ found: [String: Int], quick: Bool = false) {
        mapping = nil
        guard !found.isEmpty else {
            ledNote = "The mapping run found no keys."
            return
        }
        var map = found
        if quick {
            guard let solved = solveChain(found) else {
                ledNote = "The quick run could not pin the chain down from \(found.count) presses; run the full mapping."
                return
            }
            map = solved
        }
        ledMap = map
        let found = map
        let url = sessionsRoot.appendingPathComponent("leds.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(found).write(to: url, options: [.atomic])
        ledNote = "Mapped \(found.count) keys; saved \(url.path)."
        updateLEDs()
    }

    /// Both halves' chains, solved from the probe presses, as a key to LED index map; nil if either half is unsolved.
    private func solveChain(_ found: [String: Int]) -> [String: Int]? {
        let perHalf = LEDChain.perHalf * LEDChain.perHalf
        let wired = Set(drawing?.keys.map(\.id) ?? [])
        var map: [String: Int] = [:]
        for half in 0 ..< 2 {
            let rowOffset = half * LEDChain.perHalf
            var presses: [Int: (row: Int, col: Int)] = [:]
            for (key, index) in found where index / perHalf == half {
                let parts = key.split(separator: ",").compactMap { Int($0) }
                guard parts.count == 2 else { continue }
                presses[index % perHalf] = (parts[0] - rowOffset, parts[1])
            }
            guard let layout = LEDChain.solve(presses) else { return nil }
            for local in 0 ..< perHalf {
                let p = layout.position(of: local)
                let key = "\(p.row + rowOffset),\(p.col)"
                if wired.contains(key) { map[key] = half * perHalf + local }
            }
        }
        return map
    }

    /// `mapping-runs.jsonl` beside the sessions: one line per run with every light and press.
    func logMapping(_ events: [[String: Any]], found: [String: Int], quick: Bool) {
        // Per half: which lit LEDs got a press, and whether every LED after some point went unanswered, which points
        // to a break in the chain (a missing jumper or a bad joint) rather than folded, keyless positions.
        let lit = events.compactMap { $0["kind"] as? String == "light" ? $0["led"] as? Int : nil }
        let answered = Set(found.values)
        let perHalf = LEDChain.perHalf * LEDChain.perHalf
        let halves: [[String: Any]] = (0 ..< 2).map { half in
            let mine = lit.filter { $0 / perHalf == half }
            let pressed = mine.filter(answered.contains)
            var summary: [String: Any] = ["half": half == 0 ? "left" : "right", "lit": mine.count, "answered": pressed.count]
            if let last = pressed.max() {
                let silentAfter = mine.filter { $0 > last }.count
                summary["lastAnswered"] = last
                summary["unansweredAfterLast"] = silentAfter
            } else {
                summary["lastAnswered"] = NSNull()
            }
            return summary
        }
        nonisolated(unsafe) let line: [String: Any] = [
            "kind": quick ? "quick" : "full", "macMs": Date().timeIntervalSince1970 * 1000,
            "found": found, "halves": halves, "events": events,
        ]
        guard var data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { return }
        data.append(0x0A)
        let url = sessionsRoot.appendingPathComponent("mapping-runs.jsonl")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }

    /// After a re-run over some LEDs: those LEDs' old entries are dropped and the new presses written in.
    func mergeMapping(_ found: [String: Int], retried: [Int]) {
        mapping = nil
        var map = ledMap.filter { !retried.contains($0.value) }
        for (key, index) in found { map[key] = index }
        ledMap = map
        let url = sessionsRoot.appendingPathComponent("leds.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(map).write(to: url, options: [.atomic])
        ledNote = "Re-ran \(retried.count) LEDs: \(found.count) answered; \(map.count) keys mapped."
        updateLEDs()
    }

    func testLEDs(_ which: String) {
        ledSender.reset()
        if let index = Int(which) {
            ledSender.want([index: LEDMapping.glow])
        } else {
            ledSender.want(Dictionary(uniqueKeysWithValues: (0 ..< LEDSender.count).map { ($0, LEDMapping.glow) }))
        }
    }
}
