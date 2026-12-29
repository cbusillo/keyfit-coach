import Foundation

/// Basic-typing lessons (cbusillo/keyfit-coach#32's design, with its proposed defaults while its four questions are
/// open): stages from the home row to common words, each item a key or a word; the target lights late, only after a
/// delay that grows as the item is learned (late glow); the first try of each item each day gets no glow at all
/// (cold recall); and a set is about six minutes, a minute of warm-up, a shuffled measured block, then practice
/// on missed moves, missed keys, and slow or wrong items.
public enum Lessons {
    /// One thing to type: a key, or the keys of a word in order. Keys are "row,col" on the base layer.
    public struct Item: Codable, Equatable, Hashable, Sendable {
        public var id: String
        public var prompt: String
        public var keys: [String]
        /// The word to type; nil for a single key.
        public var word: String?
        /// Which of its keys take Shift; nil where Shift is not looked at.
        public var capitals: Set<Int>?

        public init(id: String, prompt: String, keys: [String], word: String? = nil, capitals: Set<Int>? = nil) {
            self.word = word
            self.capitals = capitals
            self.id = id
            self.prompt = prompt
            self.keys = keys
        }

        /// What to type, shown large. A word shows the Space that ends it: without the mark nothing said the word was not
        /// over, and the hands stopped there. A named key looks like a key: shown bare, "Space" was typed out as a word.
        public var shown: String {
            word.map { $0 + (keys.count > $0.count ? "␣" : "") } ?? (prompt.count == 1 ? prompt : "[ \(prompt) ]")
        }
    }

    public struct Stage: Equatable, Sendable {
        public var name: String
        public var items: [Item]
    }

    /// The letter rows with the keys typing needs beside them, and after each row the words it makes possible. Space
    /// and Backspace come first: they are in every word and every correction, and the thumbs have to learn them.
    /// Words end with their Space. Correcting is practised on real slips only: with a made-up one, the wrong
    /// letter on screen gets typed again.
    static let plan: [(name: String, keys: [String], words: [String])] = [
        ("Home row", "asdfghjkl;".map(String.init) + ["Space", "Bksp"], []),
        ("Home-row words", [], ["as", "ask", "add", "all", "dad", "had", "has", "half", "glass", "flag"]),
        ("Top letter row", "qwertyuiop".map(String.init) + ["Shift"], []),
        ("Home and top words", [], ["the", "you", "are", "that", "this", "were", "said", "they", "just", "would", "their", "people"]),
        ("Bottom letter row", "zxcvbnm,./'".map(String.init) + ["Enter", "Tab", "Esc"], []),
        ("Common words", [], [
            "and", "for", "not", "but", "can", "one", "out", "get", "him", "how", "new", "now", "with", "have", "from", "will", "what",
            "when", "come", "back", "much", "very", "been", "make", "even", "next", "zoom",
        ]),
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
                position(label).map { Item(id: "key \(label)", prompt: label, keys: [$0]) }
            }
            let words = stage.words.compactMap { word in
                places(word).map { Item(id: "word \(word)", prompt: word, keys: $0 + space, word: word) }
            }
            return Stage(name: stage.name, items: keys + words)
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
        /// For the light that waits by the key's own time (LightRule.own): how often it has been tried, whether the last try slipped, and
        /// the longest wait for a key in each of the latest tries that show his own pace. nil from before they were kept.
        public var met: Int?
        public var slippedLast: Bool?
        public var ownMs: [Double]?
        /// Whether its latest first try of a later day was right, from memory. nil until there has been one.
        public var kept: Bool?

        public init() {}

        /// Every field may be missing: progress saved by an older build is kept, not thrown away for lacking a newer field.
        public init(from decoder: any Decoder) throws {
            let saved = try decoder.container(keyedBy: CodingKeys.self)
            delayMs = try saved.decodeIfPresent(Double.self, forKey: .delayMs) ?? 0
            lastDay = try saved.decodeIfPresent(String.self, forKey: .lastDay)
            recent = try saved.decodeIfPresent([Bool].self, forKey: .recent) ?? []
            bestMs = try saved.decodeIfPresent(Double.self, forKey: .bestMs)
            met = try saved.decodeIfPresent(Int.self, forKey: .met)
            slippedLast = try saved.decodeIfPresent(Bool.self, forKey: .slippedLast)
            ownMs = try saved.decodeIfPresent([Double].self, forKey: .ownMs)
            kept = try saved.decodeIfPresent(Bool.self, forKey: .kept)
        }
    }

    /// When a key lights up. `growing`: at once at first and after a slip, then 300 ms later after each clean try. On new keys that is nearly
    /// always before an answer from memory could come. `own`: a new key lights at once twice, to show where it is, and once after a
    /// slip; otherwise the light waits half as long again as the key usually takes, so a far key gets longer by itself.
    public enum LightRule: String, Codable, Sendable { case growing, own }

    static let showings = 2, ownKept = 8, ownEnough = 2
    static let ownShare = 1.5, ownUnknownMs = 1700.0, ownRange = 1000.0 ... 3000.0

    /// The wait under `own` for something already shown. Only tries at the person's own pace count toward it (see Run.press), so waiting for
    /// the light can never make the wait longer.
    static func ownWait(_ p: Progress) -> Double {
        guard let own = p.ownMs, own.count >= ownEnough else { return ownUnknownMs }
        return min(max(ownShare * own.sorted()[own.count / 2], ownRange.lowerBound), ownRange.upperBound)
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
    /// An item goes well when at least this many of its latest chances were clean and before the glow.
    public static let learnedOf = (enough: 3, latest: 4)
    /// The measured block takes this many items at most, so practice always gets its share of the set.
    public static let measuredItems = 12

    /// The delay after a try: longer after every clean one, so the next is a little more from memory, and back to
    /// nothing after a wrong key.
    public static func nextDelay(_ delayMs: Double, wrong: Bool) -> Double {
        wrong ? 0 : min(delayMs + delayStepMs, delayMaxMs)
    }

    /// Going well within practice: enough to go on to what comes next, and to come up less.
    public static func goingWell(_ p: Progress?) -> Bool { (p?.recent.filter { $0 }.count ?? 0) >= learnedOf.enough }

    /// Going well, and right on its first try of a later day: how well practice goes says little of what is kept (Soderstrom and Bjork 2015).
    /// That one later day is enough is judgement.
    public static func learned(_ p: Progress?) -> Bool { goingWell(p) && p?.kept == true }

    /// Where the letters that have been learned sit: single letters only, so new keys, numbers and marks always show.
    public static func knownLetters(_ items: [Item], progress: [String: Progress]) -> Set<String> {
        Set(items.filter { $0.word == nil && $0.prompt.count == 1 && $0.prompt.first!.isLetter && goingWell(progress[$0.id]) }.flatMap(\.keys))
    }

    /// The stages open now: the first, and each one after a stage whose items all go well, so that nobody waits for the next day. A stage once worked on
    /// stays open: a slip on an old key brings the key back in practice, not the whole level.
    public static func openStages(_ stages: [Stage], progress: [String: Progress]) -> Int {
        let learnedInRow = stages.prefix { $0.items.allSatisfy { goingWell(progress[$0.id]) } }.count
        // The bottom row comes in once the rows above go well enough, however their words do.
        if course(stages, progress: progress) != .firstRows, let bottom = stages.firstIndex(where: { $0.items.contains { $0.id == "key z" } }) { return max(bottom + 1, learnedInRow + 1).clamped(to: 1 ... stages.count) }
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
        /// "warm-up", "measure", "new keys", "sentences" or "practice".
        public var block: String
        /// The finger meant for the first key ("index"), and the one the headset saw press it, with its confidence
        /// from 0 to 1. Filled in by the apps; nil until known.
        public var finger: String?
        public var fingerSeen: String?
        public var fingerConfidence: Double?
        /// The keys actually pressed for it, in order. Differs from the item's keys when a same-label key was used,
        /// such as the pinky Shift for the thumb Shift, which shows the move to the thumb over time.
        public var pressed: [String]?
        /// How long the light waited, and by which rule. nil in tries from before it was kept.
        public var waitMs: Double?
        public var light: LightRule?
        /// When its first key went down, right or wrong: a word's speed is taken from there, as a sentence's is in the typing test.
        public var firstMacMs: Double?
        /// The keys that were missed: what was wanted at each slip, but not at what was typed on after it.
        public var missed: [String]?
        /// Where in the item each of them is. nil in tries from before it was kept.
        public var missedAt: [Int]?
        /// Its key was lit from the start: shown, not asked. Such a try counts for nothing but having been shown.
        public var taught: Bool?
        /// Asked for a mix-up, with time left out of everything: rushed, the practised wrong finger is there before the right one.
        public var unhurried: Bool?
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
        private let habits: Set<String>
        private let light: LightRule
        private let plan: Plan?
        private let shiftKeys: Set<String>
        /// When the new keys and the sentences are over, once the measured block is.
        private var untilMs: (newKeys: Double, sentences: Double)?
        private var asked: Set<String> = []
        private var sinceNew = 0
        /// The longest wait for a key in the try so far, and when the last one came.
        private var longestMs = 0.0
        private var lastKeyAt = 0.0
        private var wrong: [String] = []
        /// Wrong keys in the word so far, still to erase.
        public private(set) var extra: [String] = []
        private var missed: [String] = []
        private var missedAt: [Int] = []
        private var ladders: [Ladder] = []
        /// Single keys still to be asked, each a few times.
        private var singles: [Item] = []
        /// For two mixed-up letters: what is still to be asked, drawn at random.
        private var deck: [Item] = []
        private var fromDeck = false
        private let deckItems: [Item]
        /// The ladder the current item is from.
        private var climbing: Int?
        private var practised = 0
        private var firstAt: Double?
        /// The wrong key just pressed, until the right one or Backspace follows it.
        public private(set) var slipped: String?
        private var aided = false
        private var measureQueue: [Item]?
        private let startedAt: Double
        private let today: String

        /// `sameAs` lists, per key, the other keys with the same label: pressing one of them counts as the key.
        /// `eraseKey` is Backspace. In a word a slip stays until it is erased, as in any text; a single key's slip is not
        /// kept, and reaching for Backspace after it is not another slip. `habits` are items another finger is used to (FingerReview).
        public init(items: [Item], progress: [String: Progress], at: Double, today: String, sameAs: [String: Set<String>] = [:],
                    eraseKey: String? = nil, habits: Set<String> = [], light: LightRule = .growing, focus: Focus = Focus(), plan: Plan? = nil,
                    shiftKeys: Set<String> = []) {
            self.plan = plan
            self.shiftKeys = shiftKeys
            ladders = focus.moves.compactMap { Ladder($0, items: items) }
            deckItems = focus.mixup.map { Lessons.deck($0, items: items) } ?? []
            deck = deckItems
            singles = items.filter { focus.keys.contains($0.id) }.flatMap { Array(repeating: $0, count: Self.singleTries) }
            self.light = light
            self.eraseKey = eraseKey
            self.habits = habits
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
            fromDeck = false
            let elapsed = (at - startedAt) / 1000
            if elapsed >= setSeconds { done = true; current = nil; return }
            // Never the same item twice in a row: the screen would not change, so nobody could tell it was asked again.
            let others = items.filter { $0.id != trials.last?.item }
            let fresh = others.isEmpty ? items : others
            let item: Item
            let shares = (plan?.course ?? .firstRows).shares
            if elapsed < shares.warmUp {
                block = "warm-up"
                // A short one is for the day's first tries: what has not been asked yet today, single keys first.
                let due = shares.warmUp < warmUpSeconds ? fresh.filter { progress[$0.id]?.lastDay != today } : []
                let first = due.filter { $0.word == nil }
                item = (first.isEmpty ? due : first).randomElement(using: &random) ?? fresh.randomElement(using: &random)!
            } else if case var queue = measureQueue ?? Array(items.shuffled(using: &random).prefix(measuredItems)), !queue.isEmpty {
                block = "measure"
                item = queue.remove(at: queue.firstIndex { $0.id != trials.last?.item } ?? 0)
                measureQueue = queue
            } else if let new = newKey(at: at, seconds: shares.newKeys, using: &random) {
                block = "new keys"
                item = new
            } else if let sentence = sentence(at: at, seconds: shares.sentences, using: &random) {
                block = "sentences"
                item = sentence
            } else {
                block = "practice"
                item = practice(fresh, using: &random)
            }
            current = item
            typed = 0
            pressed = []
            wrong = []
            missed = []
            missedAt = []
            firstAt = nil
            extra = []
            slipped = nil
            aided = false
            shownAt = at
            let p = progress[item.id] ?? Progress()
            cold = p.lastDay != today
            if fromDeck {
                // From memory every time, also after a slip: a key lit at once would say which of the two it is.
                (cold, wait) = (cold && (p.met ?? (p.lastDay == nil ? 0 : showings)) > 0, coldGlowMs)
            } else if light == .own {
                // Anything tried before this was kept has been shown long since.
                let met = p.met ?? (p.lastDay == nil ? 0 : showings)
                let show = item.word == nil && (met < showings || p.slippedLast == true)
                cold = cold && met > 0
                wait = show ? 0 : cold ? coldGlowMs : ownWait(p)
            } else {
                wait = cold ? coldGlowMs : p.delayMs
            }
            longestMs = 0
            lastKeyAt = at
            glowAt = at + wait
        }

        /// The new keys come in one after the other, each shown twice and then asked among those before it and words that use them.
        private mutating func newKey(at: Double, seconds: Double, using random: inout some RandomNumberGenerator) -> Item? {
            if untilMs == nil {
                let end = at + (plan?.newKeys.isEmpty == false ? seconds * 1000 : 0)
                untilMs = (end, end + (plan?.sentences.isEmpty == false ? (plan?.course ?? .firstRows).shares.sentences * 1000 : 0))
            }
            guard let plan, let untilMs, at < untilMs.newKeys else { return nil }
            defer { sinceNew += 1 }
            let last = trials.last?.item
            if let next = plan.newKeys.first(where: { !asked.contains($0.id) }), asked.isEmpty || sinceNew >= 5 {
                asked.insert(next.id)
                sinceNew = 0
                return next
            }
            let shown = plan.newKeys.filter { asked.contains($0.id) }, still = Set(plan.newKeys.filter { !asked.contains($0.id) }.flatMap(\.keys))
            // Its second showing right after one other thing.
            if let again = shown.last, again.id != last, trials.count(where: { $0.item == again.id }) < Lessons.showings { return again }
            let used = Dictionary(grouping: trials.filter { $0.block == "new keys" }.flatMap { $0.pressed ?? [] }) { $0 }.mapValues(\.count)
            func isIn(_ key: Item) -> Bool {
                used[key.keys[0], default: 0] >= Lessons.usedEnough || trials.count { $0.item == key.id } >= Lessons.aloneAtMost && !plan.newWords.contains { $0.keys.contains(key.keys[0]) }
            }
            if still.isEmpty, shown.allSatisfy(isIn) { return nil }
            // Those whose keys have been used least go first, and none twice while there are others.
            let wanting = Set(shown.filter { !isIn($0) }.flatMap(\.keys))
            let open = plan.newWords.filter { $0.id != last && still.isDisjoint(with: $0.keys) && !wanting.isDisjoint(with: $0.keys) }, once = open.filter { !asked.contains($0.id) }
            let words = once.isEmpty ? open : once, keys = shown.filter { key in key.id != last && trials.count { $0.item == key.id } < Lessons.aloneAtMost }
            if let word = words.randomElement(using: &random), keys.isEmpty || Double.random(in: 0 ..< 1, using: &random) < 0.5 {
                asked.insert(word.id)
                return word
            }
            if let key = keys.randomElement(using: &random) { return key }
            // Something known, between those still to come.
            return items.filter { $0.id != last }.randomElement(using: &random)
        }

        /// One not met yet, or met least.
        private mutating func sentence(at: Double, seconds: Double, using random: inout some RandomNumberGenerator) -> Item? {
            guard let plan, let untilMs, at < untilMs.sentences else { return nil }
            let left = plan.sentences.filter { !asked.contains($0.id) }, least = left.map { progress[$0.id]?.met ?? 0 }.min()
            guard let one = left.filter({ (progress[$0.id]?.met ?? 0) == least }).randomElement(using: &random) else { return nil }
            asked.insert(one.id)
            return one
        }

        /// How much of the set's time had gone when the item came up, 0 to 1: it moves once per item, never while typing one.
        public var share: Double { min(1, max(0, (shownAt - startedAt) / 1000 / setSeconds)) }

        public func glowing(at: Double) -> Bool { current != nil && at >= glowAt }
        /// The key wanted next: Backspace while a word has a slip to erase.
        /// Whether the next key wants Shift with it.
        public var wantsShift: Bool { extra.isEmpty && current?.capitals?.contains(typed) == true }
        public var wantedKey: String? {
            extra.isEmpty ? current.flatMap { typed < $0.keys.count ? $0.keys[typed] : nil } : eraseKey
        }

        /// The key wanted when `key` is a slip that says something of the finger: not Backspace, not what is typed on after a slip, and not the
        /// word's next letter come too early.
        public func missing(_ key: String) -> String? {
            guard let item = current, extra.isEmpty, !(item.capitals != nil && shiftKeys.contains(key)), let wanted = wantedKey, key != wanted, key != eraseKey, sameAs[wanted]?.contains(key) != true,
                  typed + 1 >= item.keys.count || item.keys[typed + 1] != key else { return nil }
            return wanted
        }

        /// A key went down. Returns true when it finished the item.
        public mutating func press(_ key: String, shift: Bool = false, at: Double) -> Bool {
            guard let item = current, let wanted = wantedKey else { return false }
            // Shift types nothing by itself.
            if item.capitals != nil, shiftKeys.contains(key) { return false }
            firstAt = firstAt ?? at
            // A letter with Shift where none belongs, or without, is a slip as any other. A space is a space.
            let wrongCase = item.capitals.map { typed < item.prompt.count && item.prompt[item.prompt.index(item.prompt.startIndex, offsetBy: typed)] != " " && $0.contains(typed) != shift } ?? false
            if item.word != nil, let eraseKey {
                if key == eraseKey {
                    // The light was seen, whatever is erased after it.
                    if at >= glowAt { aided = true }
                    if extra.isEmpty {
                        // Nothing wrong to erase: it takes a right letter, as it would in any text.
                        if typed > 0 { typed -= 1; pressed.removeLast() }
                    } else {
                        extra.removeLast()
                    }
                    slipped = nil
                    glowAt = wrong.isEmpty ? at + wait : at
                    return false
                }
                if !extra.isEmpty || wrongCase || key != wanted && sameAs[wanted]?.contains(key) != true {
                    extra.append(key)
                    // Typing on after a slip is not having noticed it: Backspace was not missed, nor the letter again.
                    if extra.count == 1 { (missed, missedAt) = (missed + [wanted], missedAt + [typed]) }
                    wrong.append(key)
                    slipped = key
                    glowAt = min(glowAt, at)
                    return false
                }
            }
            guard key == wanted || sameAs[wanted]?.contains(key) == true else {
                if key == eraseKey, !wrong.isEmpty {
                    slipped = nil
                    return false
                }
                wrong.append(key)
                (missed, missedAt) = (missed + [wanted], missedAt + [typed])
                slipped = key
                glowAt = min(glowAt, at)  // light it now
                return false
            }
            slipped = nil
            if at >= glowAt { aided = true }
            longestMs = max(longestMs, at - lastKeyAt)
            lastKeyAt = at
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
                                wrong: wrong, cold: cold, block: block, pressed: pressed, waitMs: wait, light: light,
                                firstMacMs: firstAt, missed: missed, missedAt: missedAt, taught: wait == 0, unhurried: fromDeck ? true : nil))
            if let climbing { ladders[climbing].done(clean: wrong.isEmpty) }
            var p = progress[item.id] ?? Progress()
            if meant, wait > 0, wait >= chanceMs || !wrong.isEmpty { p.recent = (p.recent + [beforeGlow]).suffix(learnedOf.latest) }
            // His own pace: from memory, or with the light there from the start. A try that waited for the light says how long the light took.
            if !fromDeck, wrong.isEmpty, beforeGlow || wait == 0 { p.ownMs = ((p.ownMs ?? []) + [longestMs]).suffix(ownKept) }
            p.met = (p.met ?? (p.lastDay == nil ? 0 : showings)) + 1
            // Of a later day: the first ever is not remembering.
            if cold, p.lastDay != nil { p.kept = meant && beforeGlow }
            p.slippedLast = !wrong.isEmpty
            p.lastDay = today
            p.delayMs = nextDelay(p.delayMs, wrong: !wrong.isEmpty)
            if wrong.isEmpty, wait > 0, !fromDeck {
                let ms = at - shownAt
                if let best = p.bestMs, ms < best { newBests.append((item.id, ms)) }
                if ms < (p.bestMs ?? .infinity) { p.bestMs = ms }
            }
            progress[item.id] = p
            current = nil
            return true
        }

        static let singleTries = 5, deckShare = 0.3
        /// Beside sentences what was missed has less time, and this comes first.
        static let shortDeckShare = 0.5

        /// Of every five, one from the moves being worked on, one of the single keys, and the rest of all that is open. So a piece has to be
        /// recalled each time, and is spread over the lesson.
        private mutating func practice(_ fresh: [Item], using random: inout some RandomNumberGenerator) -> Item {
            defer { practised += 1 }
            climbing = nil
            let last = trials.last?.item, turn = practised % 5
            // By chance and not in turn, so neither when nor which can be guessed.
            if !deck.isEmpty, Double.random(in: 0 ..< 1, using: &random) < ((plan?.course ?? .firstRows) == .firstRows ? Self.deckShare : Self.shortDeckShare), let at = deck.indices.filter({ deck[$0].id != last }).randomElement(using: &random) {
                fromDeck = true
                return deck.remove(at: at)
            }
            if turn == 0 {
                let ready = ladders.indices.filter { ladders[$0].current.map { $0.id != last } ?? false }
                // The one that has come less far, so they take turns.
                if let at = ready.min(by: { ladders[$0].asked < ladders[$1].asked }) {
                    climbing = at
                    return ladders[at].current!
                }
            } else if turn == 2, let at = singles.indices.filter({ singles[$0].id != last }).randomElement(using: &random) {
                return singles.remove(at: at)
            }
            let own = ladders.reduce(into: Set<String>()) { $0.formUnion($1.words) }.union(deckItems.map(\.id)), rest = fresh.filter { !own.contains($0.id) }
            return Self.weighted(rest.isEmpty ? fresh : rest, trials: trials, progress: progress, habits: habits, using: &random)
        }

        /// What an id in `trials` stands for: an open item, or a piece or word asked for a move's sake.
        public func item(_ id: String) -> Item? { items.first { $0.id == id } ?? plan.flatMap { plan in (plan.newKeys + plan.newWords + plan.sentences).first { $0.id == id } } ?? ladders.lazy.flatMap(\.pieces).first { $0.id == id } ?? deckItems.first { $0.id == id } }

        /// Practice picks slow or wrong items more often: weight is the item's median time per key over the set's, doubled
        /// while one of its latest two tries had a wrong key and again where another finger is used to the key, and at least 1. One that goes well comes up a quarter as often, so new ones get the time.
        static func weighted(_ items: [Item], trials: [Trial], progress: [String: Progress] = [:], habits: Set<String> = [],
                             using random: inout some RandomNumberGenerator) -> Item {
            func median(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.sorted()[values.count / 2] }
            let length = Dictionary(items.map { ($0.id, Double(max(1, $0.keys.count))) }, uniquingKeysWith: { $1 })
            let overall = median(trials.filter { $0.unhurried != true }.compactMap { trial in length[trial.item].map { trial.ms / $0 } }) ?? 1
            let weights = items.map { item -> Double in
                let mine = trials.filter { $0.item == item.id && $0.unhurried != true }
                var weight = max(1, (median(mine.map { $0.ms / (length[$0.item] ?? 1) }) ?? overall) / overall)
                if mine.suffix(2).contains(where: { !$0.wrong.isEmpty }) { weight *= 2 }
                if habits.contains(item.id) { weight *= 2 }
                // Not when it was forgotten overnight.
                if goingWell(progress[item.id]), progress[item.id]?.kept != false { weight /= 4 }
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

private extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}
