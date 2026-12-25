import Foundation

/// Basic-typing lessons (cbusillo/keyfit-coach#32's design, with its proposed defaults while its four questions are
/// open): stages from the home row to common words, each item a key, a word or a slip to fix; the target lights late, only after a
/// delay that grows as the item is learned (late glow); the first try of each item each day gets no glow at all
/// (cold recall); and a set is about six minutes, a minute of warm-up, a shuffled measured block, then practice
/// weighted toward slow or wrong items.
public enum Lessons {
    /// One thing to type: a key, or the keys of a word in order. Keys are "row,col" on the base layer.
    public struct Item: Codable, Equatable, Hashable, Sendable {
        public var id: String
        public var prompt: String
        public var keys: [String]
        /// The word to type, and for a fix the slip on screen to turn into it. nil for a single key.
        public var word: String?
        public var slip: String?

        public init(id: String, prompt: String, keys: [String], word: String? = nil, slip: String? = nil) {
            self.word = word
            self.slip = slip
            self.id = id
            self.prompt = prompt
            self.keys = keys
        }

        /// Wrong letters to erase and type again, rather than something to type.
        public var isFix: Bool { slip != nil }

        /// Letters the slip and the word start with alike, and how many Backspaces take the slip back to them.
        private var kept: Int { slip.map { zip($0, word ?? "").prefix { $0 == $1 }.count } ?? 0 }
        private func erasesLeft(_ typed: Int) -> Int { max(0, (slip?.count ?? 0) - kept - typed) }

        /// What to show large after `typed` of its keys: the letters done, the one to type now, and in a fix the wrong
        /// ones still to erase.
        public func pieces(typed: Int) -> [TypingTest.Piece] {
            // A named key looks like a key: shown bare, "Space" was typed out as a word.
            guard let word else { return [TypingTest.Piece(text: prompt.count == 1 ? prompt : "[ \(prompt) ]", state: .rest)] }
            var pieces: [TypingTest.Piece] = []
            func add(_ text: some StringProtocol, _ state: TypingTest.Piece.State) {
                if !text.isEmpty { pieces.append(TypingTest.Piece(text: String(text), state: state)) }
            }
            if let slip, erasesLeft(typed) > 0 {
                let shown = slip.dropLast(typed)
                add(shown.prefix(kept), .done)
                add(shown.dropFirst(kept), .wrong)
                return pieces
            }
            let done = typed - (slip.map { $0.count - kept } ?? 0) + kept
            let all = word + (keys.count > (slip.map { $0.count - kept } ?? 0) + word.count - kept ? "␣" : "")
            add(all.prefix(done), .done)
            add(all.dropFirst(done).prefix(1), .next)
            add(all.dropFirst(done + 1), .rest)
            return pieces
        }

        /// What to do now, in words.
        public func step(typed: Int) -> String {
            guard let word, isFix else { return word != nil ? "Type this word, then Space" : prompt.count == 1 ? "Type this key" : "Press the \(prompt) key" }
            let left = erasesLeft(typed)
            if left > 0 { return "This should say \"\(word)\". Press Backspace \(left == 1 ? "once" : "\(left) times")." }
            return typed < keys.count - 1 ? "Now type the marked letter." : "Now press Space."
        }
    }

    public struct Stage: Equatable, Sendable {
        public var name: String
        public var items: [Item]
    }

    /// The letter rows with the keys typing needs beside them, and after each row the words it makes possible. Space
    /// and Backspace come first: they are in every word and every correction, and the thumbs have to learn them.
    /// Words end with their Space. A fix shows a slip, to erase with Backspace and type right: correcting is a skill of
    /// its own here, but nobody is asked to make a mistake on purpose.
    static let plan: [(name: String, keys: [String], words: [String], fixes: [(slip: String, word: String)])] = [
        ("Home row", "asdfghjkl;".map(String.init) + ["Space", "Bksp"], [], []),
        ("Home-row words", [], ["as", "ask", "add", "all", "dad", "had", "has", "half", "glass", "flag"],
         [("asj", "ask"), ("hsd", "had"), ("glasd", "glass")]),
        ("Top letter row", "qwertyuiop".map(String.init) + ["Shift"], [], []),
        ("Home and top words", [], ["the", "you", "are", "that", "this", "were", "said", "they", "just", "would", "their", "people"],
         [("thr", "the"), ("yiu", "you"), ("thay", "they")]),
        ("Bottom letter row", "zxcvbnm,./'".map(String.init) + ["Enter", "Tab", "Esc"], [], []),
        ("Common words", [], [
            "and", "for", "not", "but", "can", "one", "out", "get", "him", "how", "new", "now", "with", "have", "from", "will", "what",
            "when", "come", "back", "much", "very", "been", "make", "even", "next", "zoom",
        ], [("anf", "and"), ("cam", "can"), ("fron", "from"), ("bacj", "back")]),
    ]

    /// The stages, from where each label sits on the base layer. `position` gives "row,col" for a key's label
    /// ("a", ";", "Space"), preferring a thumb key when a label is on more than one key; labels it cannot find
    /// are left out.
    public static func stages(position: (String) -> String?) -> [Stage] {
        func places(_ text: some StringProtocol) -> [String]? {
            let found = text.compactMap { position(String($0)) }
            return found.count == text.count ? found : nil
        }
        let space = position("Space").map { [$0] } ?? []
        return plan.map { stage in
            let keys = stage.keys.compactMap { label in
                position(label).map { Item(id: "key \(label)", prompt: label.count == 1 ? label.uppercased() : label, keys: [$0]) }
            }
            let words = stage.words.compactMap { word in
                places(word).map { Item(id: "word \(word)", prompt: word, keys: $0 + space, word: word) }
            }
            let fixes = stage.fixes.compactMap { fix -> Item? in
                let kept = zip(fix.slip, fix.word).prefix { $0 == $1 }.count
                guard let erase = position("Bksp"), let retype = places(fix.word.dropFirst(kept)) else { return nil }
                return Item(id: "fix \(fix.word)", prompt: "fixing \(fix.word)",
                            keys: Array(repeating: erase, count: fix.slip.count - kept) + retype + space, word: fix.word, slip: fix.slip)
            }
            return Stage(name: stage.name, items: keys + words + fixes)
        }.filter { !$0.items.isEmpty }
    }

    /// What is remembered per item across sets: the glow delay, and the day it was last tried.
    public struct Progress: Codable, Equatable, Sendable {
        public var delayMs: Double = 0
        public var lastDay: String?
        /// Whether each of the latest real chances to know it was a clean try with no glow, oldest first.
        public var recent: [Bool] = []
        /// The fastest clean try, shown to last key, in ms.
        public var bestMs: Double?

        public init() {}
    }

    public static let delayStepMs = 300.0
    public static let delayMaxMs = 1500.0
    /// Cold recall: the first try of a day lights only after this long, or after a wrong key.
    public static let coldGlowMs = 3000.0
    public static let warmUpSeconds = 60.0
    public static let setSeconds = 360.0
    /// A try counts toward knowing an item only when its glow waited at least this long, or it went wrong: nobody
    /// beats a glow that comes at once.
    public static let chanceMs = 600.0
    /// An item is learned when at least this many of its latest chances were clean and before the glow.
    public static let learnedOf = (enough: 3, latest: 4)
    /// The measured block takes this many items at most, so practice always gets its share of the set.
    public static let measuredItems = 12

    /// The delay after a try: longer after every clean one, so the next is a little more from memory, and back to
    /// nothing after a wrong key.
    public static func nextDelay(_ delayMs: Double, wrong: Bool) -> Double {
        wrong ? 0 : min(delayMs + delayStepMs, delayMaxMs)
    }

    public static func learned(_ p: Progress?) -> Bool { (p?.recent.filter { $0 }.count ?? 0) >= learnedOf.enough }

    /// The stages open now: the first, and each one after a stage whose items are all learned. A stage once worked on
    /// stays open: a slip on an old key brings the key back in practice, not the whole level.
    public static func openStages(_ stages: [Stage], progress: [String: Progress]) -> Int {
        let learnedInRow = stages.prefix { $0.items.allSatisfy { learned(progress[$0.id]) } }.count
        let begun = (stages.lastIndex { $0.items.contains { progress[$0.id] != nil } } ?? 0) + 1
        return min(max(learnedInRow + 1, begun), stages.count)
    }

    /// One try's outcome.
    public struct Trial: Codable, Equatable, Sendable {
        public var item: String
        public var shownMacMs: Double
        public var doneMacMs: Double
        /// From showing the item to its last key.
        public var ms: Double
        /// Whether every key went down before its glow, with none wrong.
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

    /// A set: warm-up, a measured block (open items once each, shuffled), then practice weighted toward items that
    /// were slow or wrong.
    public struct Run: Sendable {
        public private(set) var items: [Item]
        public private(set) var progress: [String: Progress]
        public private(set) var trials: [Trial] = []
        public private(set) var current: Item?
        public private(set) var shownAt = 0.0
        public private(set) var glowAt = 0.0
        private var wait = 0.0
        public private(set) var cold = false
        public private(set) var block = "warm-up"
        public private(set) var done = false
        /// Items whose clean time beat their earlier best this set, with the new time, in order.
        public private(set) var newBests: [(id: String, ms: Double)] = []
        /// How many of the current item's keys are down so far.
        public private(set) var typed = 0
        private var pressed: [String] = []
        private let sameAs: [String: Set<String>]
        private let eraseKey: String?
        private var wrong: [String] = []
        /// The wrong key just pressed, until the right one or Backspace follows it.
        public private(set) var slipped: String?
        private var aided = false
        private var measureQueue: [Item]?
        private let startedAt: Double
        private let today: String

        /// `sameAs` lists, per key, the other keys with the same label: pressing one of them counts as the key.
        /// `eraseKey` is Backspace: reaching for it after a slip is right anywhere else, so here it is not another slip.
        public init(items: [Item], progress: [String: Progress], at: Double, today: String, sameAs: [String: Set<String>] = [:],
                    eraseKey: String? = nil) {
            self.eraseKey = eraseKey
            self.items = items
            self.sameAs = sameAs
            self.progress = progress
            startedAt = at
            self.today = today
            if items.isEmpty { done = true }
        }

        /// Shows the next item. Call at the start and after each item is done.
        public mutating func next(at: Double, using random: inout some RandomNumberGenerator) {
            guard !done else { return }
            let elapsed = (at - startedAt) / 1000
            if elapsed >= setSeconds { done = true; current = nil; return }
            // Never the same item twice in a row: the screen would not change, so nobody could tell it was asked again.
            let others = items.filter { $0.id != trials.last?.item }
            let fresh = others.isEmpty ? items : others
            let item: Item
            if elapsed < warmUpSeconds {
                block = "warm-up"
                item = fresh.randomElement(using: &random)!
            } else if case var queue = measureQueue ?? Array(items.shuffled(using: &random).prefix(measuredItems)), !queue.isEmpty {
                block = "measure"
                item = queue.remove(at: queue.firstIndex { $0.id != trials.last?.item } ?? 0)
                measureQueue = queue
            } else {
                block = "practice"
                item = Self.weighted(fresh, trials: trials, progress: progress, using: &random)
            }
            current = item
            typed = 0
            pressed = []
            wrong = []
            aided = false
            shownAt = at
            let p = progress[item.id] ?? Progress()
            cold = p.lastDay != today
            wait = cold ? coldGlowMs : p.delayMs
            glowAt = at + wait
        }

        public func glowing(at: Double) -> Bool { current != nil && at >= glowAt }
        /// The key wanted next.
        public var wantedKey: String? { current.flatMap { typed < $0.keys.count ? $0.keys[typed] : nil } }

        /// A key went down. Returns true when it finished the item.
        public mutating func press(_ key: String, at: Double) -> Bool {
            guard let item = current, let wanted = wantedKey else { return false }
            guard key == wanted || sameAs[wanted]?.contains(key) == true else {
                if key == eraseKey, !wrong.isEmpty {
                    slipped = nil
                    return false
                }
                wrong.append(key)
                slipped = key
                glowAt = min(glowAt, at)  // light it now
                return false
            }
            slipped = nil
            if at >= glowAt { aided = true }
            pressed.append(key)
            typed += 1
            guard typed == item.keys.count else {
                glowAt = at + wait  // each key of a word gets its own wait
                return false
            }
            // The pinky Shift types a Shift, but it does not show that the thumb one is known.
            let meant = pressed == item.keys
            let beforeGlow = !aided && wrong.isEmpty
            trials.append(Trial(item: item.id, shownMacMs: shownAt, doneMacMs: at, ms: at - shownAt, beforeGlow: beforeGlow,
                                wrong: wrong, cold: cold, block: block, pressed: pressed))
            var p = progress[item.id] ?? Progress()
            if meant, wait >= chanceMs || !wrong.isEmpty { p.recent = (p.recent + [beforeGlow]).suffix(learnedOf.latest) }
            p.lastDay = today
            p.delayMs = nextDelay(p.delayMs, wrong: !wrong.isEmpty)
            if wrong.isEmpty {
                let ms = at - shownAt
                if let best = p.bestMs, ms < best { newBests.append((item.id, ms)) }
                if ms < (p.bestMs ?? .infinity) { p.bestMs = ms }
            }
            progress[item.id] = p
            current = nil
            return true
        }

        /// Practice picks slow or wrong items more often: weight is the item's median time per key over the set's, doubled
        /// after a wrong key, and at least 1. A learned item comes up a quarter as often, so new ones get the time.
        static func weighted(_ items: [Item], trials: [Trial], progress: [String: Progress] = [:],
                             using random: inout some RandomNumberGenerator) -> Item {
            func median(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.sorted()[values.count / 2] }
            let length = Dictionary(items.map { ($0.id, Double(max(1, $0.keys.count))) }, uniquingKeysWith: { $1 })
            let overall = median(trials.compactMap { trial in length[trial.item].map { trial.ms / $0 } }) ?? 1
            let weights = items.map { item -> Double in
                let mine = trials.filter { $0.item == item.id }
                var weight = max(1, (median(mine.map { $0.ms / (length[$0.item] ?? 1) }) ?? overall) / overall)
                if mine.contains(where: { !$0.wrong.isEmpty }) { weight *= 2 }
                if learned(progress[item.id]) { weight /= 4 }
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
