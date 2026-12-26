import CryptoKit
import Foundation

/// Everyday typing, every key with its time, kept so later questions can be asked of it. Only ever on disk encrypted.
public enum TypingLog {
    public struct Event: Codable, Equatable, Sendable {
        /// Mac time in milliseconds.
        public var ms: Double
        /// The keyboard's name, such as "Thumb Fit".
        public var keyboard: String
        /// The key's number on the HID keyboard page, or nil where recording paused: what follows is not a continuation.
        public var usage: Int?
        public var down: Bool
        public var capsLock: Bool
        /// The app in front, by its bundle identifier.
        public var app: String?

        public init(ms: Double, keyboard: String, usage: Int?, down: Bool, capsLock: Bool = false, app: String? = nil) {
            self.ms = ms
            self.keyboard = keyboard
            self.usage = usage
            self.down = down
            self.capsLock = capsLock
            self.app = app
        }
    }

    /// Full logs are deleted after this many days; the counts made from them stay.
    public static let keptDays = 30

    public struct Unreadable: Error {}

    /// One sealed block: its length, then the encrypted events. A day's file is these one after another, so a crash can
    /// cost only the last one.
    public static func seal(_ events: [Event], key: SymmetricKey) throws -> Data {
        guard let box = try AES.GCM.seal(JSONEncoder().encode(events), using: key).combined else { throw Unreadable() }
        return withUnsafeBytes(of: UInt32(box.count).littleEndian) { Data($0) } + box
    }

    /// Every event in a day's file. A block cut short at the end is left out; one that does not open is an error.
    public static func open(_ file: Data, key: SymmetricKey) throws -> [Event] {
        try blocks(file).flatMap { try JSONDecoder().decode([Event].self, from: AES.GCM.open(AES.GCM.SealedBox(combined: $0), using: key)) }
    }

    /// How much of a day's file is whole blocks. Anything after it was cut short, and has to go before more is added.
    public static func wholeLength(_ file: Data) -> Int { blocks(file).reduce(0) { $0 + 4 + $1.count } }

    private static func blocks(_ file: Data) -> [Data] {
        var blocks: [Data] = [], rest = file[...]
        while rest.count >= 4 {
            let length = rest.prefix(4).enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
            guard rest.count >= 4 + length else { break }
            blocks.append(Data(rest.dropFirst(4).prefix(length)))
            rest = rest.dropFirst(4 + length)
        }
        return blocks
    }

    /// "2026-12-26" files older than the days kept, as of `today`.
    public static func expired(_ days: [String], today: Date, calendar: Calendar = .current) -> [String] {
        guard let limit = calendar.date(byAdding: .day, value: -keptDays, to: today) else { return [] }
        return days.filter { $0 < day(limit, calendar: calendar) }
    }

    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// What one keyboard's typing shows, as counts only: nothing here can be read back as text.
public struct TypingSlips: Codable, Equatable, Sendable {
    /// Presses of any key, and characters typed in runs of steady typing with the time those runs took.
    public var presses = 0
    public var steadyCharacters = 0
    public var steadyMs = 0.0
    /// Capitals that begin a word, those whose second letter came out capital too, and those where Shift was let go
    /// less than `closeMs` before the next letter.
    public var capitals = 0
    public var shiftTooLong = 0
    public var shiftClose = 0
    /// Corrections, by what was wrong. Seen only when erased and typed again.
    public var erased = 0
    public var fixes = 0
    /// Whole words deleted at once, with Option and Backspace or, in a terminal, Control and W. nil in counts from before it was counted.
    public var wordsErased: Int?
    public var caseFixes = 0
    public var spaceFixes = 0
    public var swapFixes = 0
    /// One wrong key put right: "r for t" or "3 for e", how often.
    public var letterFixes: [String: Int] = [:]

    /// When the presses came. nil in counts from before it was kept.
    public var timing: TypingTiming?

    public static let closeMs = 30.0
    /// A longer gap than this ends a run of steady typing, and a much longer one a correction.
    static let steadyGapMs = 2000.0
    static let breakMs = 5000.0
    /// Backspace held this long repeats, and how many letters went is not known.
    static let repeatMs = 300.0

    public var wordsPerMinute: Double? { steadyMs < 60000 ? nil : Double(steadyCharacters) / 5 / (steadyMs / 60000) }

    public init() {}

    private static let plain: [Int: Character] = {
        var keys: [Int: Character] = [0x2C: " ", 0x2D: "-", 0x2E: "=", 0x2F: "[", 0x30: "]", 0x31: "\\", 0x33: ";", 0x34: "'", 0x35: "`", 0x36: ",", 0x37: ".", 0x38: "/"]
        for (i, letter) in "abcdefghijklmnopqrstuvwxyz".enumerated() { keys[4 + i] = letter }
        for (i, digit) in "1234567890".enumerated() { keys[0x1E + i] = digit }
        return keys
    }()
    private static let shifts: Set<Int> = [0xE1, 0xE5]
    /// Control, Option and Command: what is typed with them is not text.
    private static let commands: Set<Int> = [0xE0, 0xE2, 0xE3, 0xE4, 0xE6, 0xE7]
    private static let backspace = 0x2A

    /// Counts for each keyboard in `events`, which are in time order.
    public static func count(_ events: [TypingLog.Event]) -> [String: TypingSlips] {
        var readers: [String: Reader] = [:]
        for event in events {
            guard event.usage != nil else {
                for name in readers.keys { readers[name]!.forget() }
                continue
            }
            readers[event.keyboard, default: Reader()].take(event)
        }
        return readers.mapValues { reader in
            var reader = reader
            reader.forget()
            var slips = reader.slips
            slips.timing = reader.samples.totals()
            return slips
        }
    }

    /// Follows one keyboard's text just closely enough to see what was put right.
    private struct Reader {
        var slips = TypingSlips()
        var samples = TypingTiming.Samples()
        /// Beside each character of `text` and `erased`: when it came.
        private var moments: [TypingTiming.Moment] = []
        private var erasedMoments: [TypingTiming.Moment] = []
        /// The key of the last character, and the one before it still down when it came, waiting to come up.
        private var lastUsage: Int?
        private var runsInto: (usage: Int, join: TypingTiming.Join, ms: Double)?
        private var lastErasedMs: Double?
        private var down: Set<Int> = []
        private var text: [Character] = []
        private var erased: [Character] = []
        private var retyped: [Character] = []
        private var backspaceAt: Double?
        private var lastMs: Double?
        /// The last press of any key, for telling a long gap.
        private var pressedMs: Double?
        private var app: String?
        /// The word so far: how many letters, whether each was a capital, and when Shift came up after the first.
        private var word: [Bool] = []
        private var shiftUpMs: Double?

        mutating func forget() {
            judge()
            text = []
            erased = []
            retyped = []
            word = []
            shiftUpMs = nil
            lastMs = nil
            backspaceAt = nil
            down = []
            moments = []
            erasedMoments = []
            lastErasedMs = nil
            runsInto = nil
        }

        mutating func take(_ event: TypingLog.Event) {
            guard let usage = event.usage else { return }
            guard event.down else {
                down.remove(usage)
                if let first = runsInto, first.usage == usage {
                    // One report can hold a key going down and the last one coming up, in either order: that is no overlap.
                    if event.ms - first.ms >= 1 {
                        samples.joins[first.join]!.overlapped += 1
                        samples.joins[first.join]!.ms.append(event.ms - first.ms)
                        if !moments.isEmpty { moments[moments.count - 1].overlapped = true }
                    }
                    runsInto = nil
                }
                if TypingSlips.shifts.contains(usage), down.isDisjoint(with: TypingSlips.shifts) { shiftUpMs = event.ms }
                if usage == TypingSlips.backspace {
                    // It repeated: what is left on screen is not known.
                    if let at = backspaceAt, event.ms - at > TypingSlips.repeatMs { restart() }
                    backspaceAt = nil
                }
                return
            }
            slips.presses += 1
            if event.app != app || pressedMs.map({ event.ms - $0 > TypingSlips.breakMs }) ?? false {
                // After a long gap a key still held most likely came up unseen, such as when its keyboard was unplugged.
                if event.app == app { down = [] }
                judge()
                restart()
                lastMs = nil
            }
            app = event.app
            pressedMs = event.ms
            down.insert(usage)
            if TypingSlips.shifts.contains(usage) {
                shiftUpMs = nil
                return
            }
            if TypingSlips.commands.contains(usage) { return }
            guard down.isDisjoint(with: TypingSlips.commands) else {
                judge()
                if usage == TypingSlips.backspace && !down.isDisjoint(with: [0xE2, 0xE6]) || usage == 0x1A && !down.isDisjoint(with: [0xE0, 0xE4]) {
                    slips.wordsErased = (slips.wordsErased ?? 0) + 1
                }
                restart()
                lastMs = nil
                return
            }
            if usage == TypingSlips.backspace {
                backspaceAt = event.ms
                if erased.isEmpty || !retyped.isEmpty, let lastMs { samples.beforeFixing.append(event.ms - lastMs) }
                erase()
                lastErasedMs = event.ms
                // Speed is of typing between corrections: neither their keys nor their time.
                lastMs = nil
                return
            }
            guard let plain = TypingSlips.plain[usage] else {
                // An arrow, Enter, Tab or the like: the cursor may be anywhere now.
                judge()
                restart()
                lastMs = nil
                return
            }
            let shifted = !down.isDisjoint(with: TypingSlips.shifts)
            type(plain, shifted: shifted, event)
        }

        private mutating func restart() {
            text = []
            moments = []
            erasedMoments = []
            lastErasedMs = nil
            erased = []
            retyped = []
            word = []
        }

        private mutating func erase() {
            slips.erased += 1
            word = []
            if !retyped.isEmpty { judge() }
            guard let last = text.popLast(), let moment = moments.popLast() else { erased = []; erasedMoments = []; return }
            erased.insert(last, at: 0)
            erasedMoments.insert(moment, at: 0)
        }

        private mutating func type(_ plain: Character, shifted: Bool, _ event: TypingLog.Event) {
            if let lastMs, event.ms - lastMs <= TypingSlips.steadyGapMs {
                slips.steadyCharacters += 1
                slips.steadyMs += event.ms - lastMs
            }
            let moment = time(plain, shifted: shifted, event)
            lastMs = event.ms
            lastUsage = event.usage
            lastErasedMs = nil
            if plain.isLetter, !event.capsLock {
                // The second letter shows whether Shift was let go in time; a third in small letters, that it was not an
                // abbreviation.
                if word == [true], !shifted, let up = shiftUpMs, event.ms - up < TypingSlips.closeMs { slips.shiftClose += 1 }
                if word == [true, true], !shifted { slips.shiftTooLong += 1 }
                word.append(shifted)
                if word == [true] { slips.capitals += 1 }
            } else {
                word = []
            }
            let character = shifted ? Character(plain.uppercased()) : plain
            text.append(character)
            moments.append(moment)
            if text.count > 200 {
                text.removeFirst(100)
                moments.removeFirst(100)
            }
            if !erased.isEmpty {
                retyped.append(character)
                if retyped.count == erased.count + 1 { judge() }
            }
        }

        /// Times a character against the one before it, still last in `text`.
        private mutating func time(_ plain: Character, shifted: Bool, _ event: TypingLog.Event) -> TypingTiming.Moment {
            if let lastErasedMs { samples.afterFixing.append(event.ms - lastErasedMs) }
            guard let lastMs, let before = text.last else { return .init() }
            let gap = event.ms - lastMs, stillDown = lastUsage.map(down.contains) ?? false && lastUsage != event.usage
            let join: TypingTiming.Join? = before.isLetter && plain.isLetter ? .letters : before.isLetter && plain == " " ? .letterThenSpace
                : before == " " && plain.isLetter ? .spaceThenLetter : nil
            // A capital waits for Shift, which is another matter.
            if let join, !shifted, !before.isUppercase {
                switch join {
                case .letters where gap <= TypingSlips.steadyGapMs:
                    samples.keys[plain, default: []].append(gap)
                    samples.pairs["\(before)\(plain)", default: []].append(gap)
                case .letters: break
                case .letterThenSpace: samples.intoSpace.append(gap)
                case .spaceThenLetter: samples.intoWord.append(gap)
                }
                samples.joins[join, default: (0, 0, [])].pairs += 1
                if stillDown, let lastUsage { runsInto = (lastUsage, join, event.ms) }
            }
            return .init(gap: gap)
        }

        /// What the last correction put right, from what was erased and what was typed in its place.
        private mutating func judge() {
            defer { erased = []; retyped = []; erasedMoments = [] }
            let new = Array(retyped.prefix(erased.count))
            guard !erased.isEmpty, new.count == erased.count, new != erased else { return }
            slips.fixes += 1
            let old = erased, at = zip(old, new).enumerated().first { $0.element.0 != $0.element.1 }!.offset
            if String(old).lowercased() == String(new).lowercased() { slips.caseFixes += 1; return }
            if old.contains(" ") || new.contains(" "), old[at] == " " || new[at] == " " {
                slips.spaceFixes += 1
                samples.spaceFixed(old: old, new: new, at: at, moments: erasedMoments)
                return
            }
            if at + 1 < old.count, old[at] == new[at + 1], old[at + 1] == new[at] {
                slips.swapFixes += 1
                samples.letterSlips.append(erasedMoments[at + 1])
                return
            }
            // More than one letter changed: another word, not a slip.
            guard zip(old, new).filter({ $0 != $1 }).count == 1 else { return }
            slips.letterFixes["\(old[at].lowercased()) for \(new[at].lowercased())", default: 0] += 1
        }
    }
}
