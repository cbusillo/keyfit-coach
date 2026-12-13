import Foundation

/// Basic-typing lessons (cbusillo/keyfit-coach#32's design, with its proposed defaults while its four questions are
/// open): stages from the home row to short words, each item a key or a word; the target lights late, only after a
/// delay that grows as the item is learned (late glow); the first try of each item each day gets no glow at all
/// (cold recall); and a set is about six minutes, a minute of warm-up, a fixed measured block, then practice
/// weighted toward slow or wrong items.
public enum Lessons {
    /// One thing to type: a key, or the keys of a word in order. Keys are "row,col" on the base layer.
    public struct Item: Codable, Equatable, Hashable, Sendable {
        public var id: String
        public var prompt: String
        public var keys: [String]

        public init(id: String, prompt: String, keys: [String]) {
            self.id = id
            self.prompt = prompt
            self.keys = keys
        }
    }

    public struct Stage: Equatable, Sendable {
        public var name: String
        public var items: [Item]
    }

    public static let homeRow = "asdfjkl;"
    public static let topRow = "qwertyuiop"
    public static let bottomRow = "zxcvbnm,./"
    /// The keys typing needs besides letters, by their keymap label.
    public static let typingKeys = ["Space", "Bksp", "Shift", "Enter", "Tab", "Esc"]
    /// Short, common words, home row first.
    public static let words = [
        "as", "ask", "add", "all", "dad", "had", "has", "the", "and", "for", "you", "are", "not", "but", "can", "her",
        "was", "one", "our", "out", "day", "get", "him", "his", "how", "new", "now", "see", "two", "who", "did", "let",
        "put", "say", "she", "use", "that", "with", "have", "this", "from", "they", "will", "your", "what", "when",
    ]

    /// The stages, from where each label sits on the base layer. `position` gives "row,col" for a key's label
    /// ("a", ";", "Space"), preferring a thumb key when a label is on more than one key; labels it cannot find
    /// are left out.
    public static func stages(position: (String) -> String?) -> [Stage] {
        func keys(_ characters: String) -> [Item] {
            characters.compactMap { character in
                position(String(character)).map { Item(id: "key \(character)", prompt: String(character).uppercased(), keys: [$0]) }
            }
        }
        let thumbs = typingKeys.compactMap { label in position(label).map { Item(id: "key \(label)", prompt: label, keys: [$0]) } }
        let typedWords = words.compactMap { word -> Item? in
            let positions = word.compactMap { position(String($0)) }
            return positions.count == word.count ? Item(id: "word \(word)", prompt: word, keys: positions) : nil
        }
        return [
            Stage(name: "Home row", items: keys(homeRow)),
            Stage(name: "Top letter row", items: keys(topRow)),
            Stage(name: "Bottom letter row", items: keys(bottomRow)),
            Stage(name: "Thumb keys", items: thumbs),
            Stage(name: "Short words", items: typedWords),
        ].filter { !$0.items.isEmpty }
    }

    /// What is remembered per item across sets: the glow delay, and the day it was last tried.
    public struct Progress: Codable, Equatable, Sendable {
        public var delayMs: Double = 0
        public var lastDay: String?
        public var tries = 0
        public var beforeGlow = 0
        /// The fastest clean try, shown to last key, in ms.
        public var bestMs: Double?

        public init() {}
    }

    public static let delayStepMs = 150.0
    public static let delayMaxMs = 1500.0
    /// Cold recall: the first try of a day lights only after this long, or after a wrong key.
    public static let coldGlowMs = 3000.0
    public static let warmUpSeconds = 60.0
    public static let setSeconds = 360.0
    /// The next stage opens when every item of the current one is pressed before its glow at least this often.
    public static let unlockShare = 0.5

    /// The delay after a try: longer after a clean try made before the glow, back to nothing after a wrong key.
    public static func nextDelay(_ delayMs: Double, beforeGlow: Bool, wrong: Bool) -> Double {
        if wrong { return 0 }
        return beforeGlow ? min(delayMs + delayStepMs, delayMaxMs) : delayMs
    }

    /// An item is learned once tried at least three times and typed before its glow at least `unlockShare` of them.
    public static func learned(_ p: Progress?) -> Bool {
        guard let p, p.tries >= 3 else { return false }
        return Double(p.beforeGlow) / Double(p.tries) >= unlockShare
    }

    /// The stages open now: the first, and each one after a stage whose items are all learned well enough.
    public static func openStages(_ stages: [Stage], progress: [String: Progress]) -> Int {
        var open = 1
        for stage in stages.dropLast() {
            guard stage.items.allSatisfy({ learned(progress[$0.id]) }) else { break }
            open += 1
        }
        return min(open, stages.count)
    }

    /// One try's outcome.
    public struct Trial: Codable, Equatable, Sendable {
        public var item: String
        public var shownMacMs: Double
        public var doneMacMs: Double
        /// From showing the item to its last key.
        public var ms: Double
        /// Whether the first key went down before the glow.
        public var beforeGlow: Bool
        public var wrong: [String]
        public var cold: Bool
        /// "warm-up", "measure" or "practice".
        public var block: String
        /// The finger meant for the first key ("index"), and the one the headset saw press it, with its confidence
        /// from 0 to 1. Filled in by the apps; nil until known.
        public var finger: String?
        public var fingerSeen: String?
        public var fingerConfidence: Double?
        /// The keys actually pressed for it, in order. Differs from the item's keys when a same-label key was used,
        /// such as the pinky Shift for the thumb Shift, which shows the move to the thumb over time.
        public var pressed: [String]?
    }

    /// A set: warm-up, a fixed measured block (every open item once, in order), then practice weighted toward items
    /// that were slow or wrong.
    public struct Run: Sendable {
        public private(set) var items: [Item]
        public private(set) var progress: [String: Progress]
        public private(set) var trials: [Trial] = []
        public private(set) var current: Item?
        public private(set) var shownAt = 0.0
        public private(set) var glowAt = 0.0
        public private(set) var cold = false
        public private(set) var block = "warm-up"
        public private(set) var done = false
        /// Items whose clean time beat their earlier best this set, with the new time, in order.
        public private(set) var newBests: [(id: String, ms: Double)] = []
        private var typed = 0
        private var pressed: [String] = []
        private let sameAs: [String: Set<String>]
        private var wrong: [String] = []
        private var firstKeyAt: Double?
        private var measureQueue: [Item]
        private let startedAt: Double
        private let today: String

        /// `sameAs` lists, per key, the other keys with the same label: pressing one of them counts as the key.
        public init(items: [Item], progress: [String: Progress], at: Double, today: String, sameAs: [String: Set<String>] = [:]) {
            self.items = items
            self.sameAs = sameAs
            self.progress = progress
            measureQueue = items
            startedAt = at
            self.today = today
            if items.isEmpty { done = true }
        }

        /// Shows the next item. Call at the start and after each item is done.
        public mutating func next(at: Double, using random: inout some RandomNumberGenerator) {
            guard !done else { return }
            let elapsed = (at - startedAt) / 1000
            if elapsed >= setSeconds { done = true; current = nil; return }
            let item: Item
            if elapsed < warmUpSeconds {
                block = "warm-up"
                item = items.randomElement(using: &random)!
            } else if !measureQueue.isEmpty {
                block = "measure"
                item = measureQueue.removeFirst()
            } else {
                block = "practice"
                item = Self.weighted(items, trials: trials, using: &random)
            }
            current = item
            typed = 0
            pressed = []
            wrong = []
            firstKeyAt = nil
            shownAt = at
            let p = progress[item.id] ?? Progress()
            cold = p.lastDay != today
            glowAt = at + (cold ? coldGlowMs : p.delayMs)
        }

        public func glowing(at: Double) -> Bool { current != nil && at >= glowAt }
        /// The key wanted next.
        public var wantedKey: String? { current.flatMap { typed < $0.keys.count ? $0.keys[typed] : nil } }

        /// A key went down. Returns true when it finished the item.
        public mutating func press(_ key: String, at: Double) -> Bool {
            guard let item = current, let wanted = wantedKey else { return false }
            guard key == wanted || sameAs[wanted]?.contains(key) == true else {
                wrong.append(key)
                glowAt = min(glowAt, at)  // light it now
                return false
            }
            if typed == 0 { firstKeyAt = at }
            pressed.append(key)
            typed += 1
            guard typed == item.keys.count else { return false }
            let beforeGlow = (firstKeyAt ?? at) < glowAt && wrong.isEmpty
            trials.append(Trial(item: item.id, shownMacMs: shownAt, doneMacMs: at, ms: at - shownAt, beforeGlow: beforeGlow,
                                wrong: wrong, cold: cold, block: block, pressed: pressed))
            var p = progress[item.id] ?? Progress()
            p.tries += 1
            if beforeGlow { p.beforeGlow += 1 }
            p.lastDay = today
            p.delayMs = nextDelay(p.delayMs, beforeGlow: beforeGlow, wrong: !wrong.isEmpty)
            if wrong.isEmpty {
                let ms = at - shownAt
                if let best = p.bestMs, ms < best { newBests.append((item.id, ms)) }
                if ms < (p.bestMs ?? .infinity) { p.bestMs = ms }
            }
            progress[item.id] = p
            current = nil
            return true
        }

        /// Practice picks slow or wrong items more often: weight is the item's median time over the set's, doubled
        /// after a wrong key, and at least 1.
        static func weighted(_ items: [Item], trials: [Trial], using random: inout some RandomNumberGenerator) -> Item {
            func median(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.sorted()[values.count / 2] }
            let overall = median(trials.map(\.ms)) ?? 1
            let weights = items.map { item -> Double in
                let mine = trials.filter { $0.item == item.id }
                var weight = max(1, (median(mine.map(\.ms)) ?? overall) / overall)
                if mine.contains(where: { !$0.wrong.isEmpty }) { weight *= 2 }
                return weight
            }
            var pick = Double.random(in: 0 ..< weights.reduce(0, +), using: &random)
            for (item, weight) in zip(items, weights) {
                if pick < weight { return item }
                pick -= weight
            }
            return items[items.count - 1]
        }
    }
}
