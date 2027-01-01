import Foundation

/// What practice works on, from the slips of the latest lessons. A letter that comes right alone and goes wrong in a word is a missed move from the letter
/// before it, not a missed key: it is practised as pieces that grow, "ai", "aid", "said", then another word with the same move. A letter
/// missed or slow alone gets more single tries. Two keys taken for each other are neither: smaller pieces did not mend "said" while I and O were mixed
/// up, so those come in an order that cannot be guessed (Mixup).
extension Lessons {
    /// The step from one letter to the next, as it is met in `word` at `at`, the place of the second letter.
    public struct Move: Equatable, Sendable {
        public var word: String
        public var at: Int
        public var missed: Int
        public var seen: Int

        public init(word: String, at: Int, missed: Int, seen: Int) { (self.word, self.at, self.missed, self.seen) = (word, at, missed, seen) }

        public var pair: String { let letters = Array(word); return String(letters[at - 1 ... at]) }
    }

    public struct Focus: Equatable, Sendable {
        public var moves: [Move]
        /// Ids of single keys.
        public var keys: [String]
        public var mixup: Mixup?

        public init(moves: [Move] = [], keys: [String] = [], mixup: Mixup? = nil) { (self.moves, self.keys, self.mixup) = (moves, keys, mixup) }
    }

    /// Letters taken for others, such as I for O: practised together, or which one comes next could be guessed.
    public struct Mixup: Equatable, Sendable {
        /// The letters, the one more often missed first.
        public var letters: [String]
        /// The piece and the word it was met in most; nil where it was only met alone.
        public var piece: String?
        public var word: String?

        public init(letters: [String], piece: String? = nil, word: String? = nil) { (self.letters, self.piece, self.word) = (letters, piece, word) }
    }

    /// Judgement: this often between the two, and this share of the times the first was wanted.
    static let mixedUp = (times: 5, share: 0.15)
    /// Up to this many letters are practised together: those missed this often, and at least the share above. What is hit for them is not drilled for that.
    static let mixedAtOnce = 3, mixedMissed = 3

    static func mixup(_ tries: [Trial], items: [Item]) -> Mixup? {
        let letters = Dictionary(items.filter { $0.word == nil && $0.prompt.count == 1 && $0.prompt.first!.isLetter }.map { ($0.keys[0], $0.prompt.lowercased()) }, uniquingKeysWith: { first, _ in first })
        var wanted: [String: Int] = [:], hit: [String: [String: Int]] = [:]
        for trial in tries {
            for key in trial.pressed ?? [] { if let letter = letters[key] { wanted[letter, default: 0] += 1 } }
            // A slip typed on after has more wrong keys than missed ones: which belongs to which is known for the first only.
            let missed = trial.missed ?? [], pairs = missed.count == trial.wrong.count ? Array(zip(missed, trial.wrong)) : Array(zip(missed, trial.wrong).prefix(1))
            for (key, wrong) in pairs { if let a = letters[key], let b = letters[wrong], a != b { hit[a, default: [:]][b, default: 0] += 1 } }
        }
        var worst: (a: String, b: String, times: Int)?
        for (a, others) in hit {
            for (b, times) in others {
                let back = hit[b]?[a] ?? 0, share = Double(times) / Double(max(wanted[a] ?? 0, times))
                guard times >= back, times + back >= mixedUp.times, share >= mixedUp.share else { continue }
                if let now = worst, (now.times, b + a) >= (times + back, now.b + now.a) { continue }
                worst = (a, b, times + back)
            }
        }
        guard let worst else { return nil }
        var missed: [(letter: String, share: Double)] = []
        for (letter, others) in hit {
            let times = others.values.reduce(0, +), share = Double(times) / Double(max(wanted[letter] ?? 0, times))
            if times >= mixedMissed, share >= mixedUp.share { missed.append((letter, share)) }
        }
        missed.sort { $0.share == $1.share ? $0.letter < $1.letter : $0.share > $1.share }
        // One alone needs the other beside it.
        return Mixup(letters: missed.count > 1 ? missed.prefix(mixedAtOnce).map(\.letter) : [worst.a, worst.b])
    }

    /// Judgement: a move is worked on once missed this often and at least this share of the time; a single letter once missed twice, or this much slower than most.
    static let moveMissed = (times: 3, share: 0.2), keyMissed = 2, keySlow = 1.2
    static let movesAtOnce = 2, keysAtOnce = 5

    /// `trials` are those of the latest two lessons, `items` what is open. `lately`: those of a few more, since letters taken for each other come up
    /// too seldom to be told from two.
    public static func focus(_ trials: [Trial], items: [Item], lately: [Trial]? = nil) -> Focus {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        let tries = trials.filter { $0.taught != true }
        var keys: [String: (tries: Int, missed: Int, ms: [Double])] = [:]
        for trial in tries {
            guard let item = byID[trial.item], item.word == nil, item.prompt.count == 1, item.prompt.first!.isLetter else { continue }
            var one = keys[item.id] ?? (0, 0, [])
            one.tries += 1
            if !trial.wrong.isEmpty { one.missed += 1 } else if trial.unhurried != true { one.ms.append(trial.ms) }
            keys[item.id] = one
        }
        func median(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.sorted()[values.count / 2] }
        let usual = median(keys.values.flatMap(\.ms))
        let slow = keys.mapValues { one -> Double in
            guard one.ms.count >= 3, let mine = median(one.ms), let usual else { return 1 }
            return mine / usual
        }
        // Per move: how often it was met and missed, and in which words.
        var seen: [String: Int] = [:], missed: [String: [(word: String, at: Int)]] = [:]
        for trial in tries {
            guard let (text, keys) = typed(trial.item, items: byID, trials: trial) else { continue }
            // A sentence is its words, each where it stands.
            var start = 0
            for word in text.lowercased().split(separator: " ", omittingEmptySubsequences: false) {
                defer { start += word.count + 1 }
                let letters = Array(word)
                for at in letters.indices.dropFirst() { seen[String(letters[at - 1 ... at]), default: 0] += 1 }
                for (i, key) in (trial.missed ?? []).enumerated() {
                    guard let place = trial.missedAt.flatMap({ i < $0.count ? $0[i] : nil }) ?? keys.firstIndex(of: key), place - start > 0, place - start < letters.count else { continue }
                    missed[String(letters[place - start - 1 ... place - start]), default: []].append((String(word), place - start))
                }
            }
        }
        let moves = missed.compactMap { pair, places -> Move? in
            let share = Double(places.count) / Double(max(seen[pair] ?? 0, places.count))
            guard places.count >= moveMissed.times, share >= moveMissed.share else { return nil }
            // The letter alone has to come right clearly more often, or it is the key that is not known.
            let alone = keys["key \(pair.suffix(1))"].map { Double($0.missed) / Double($0.tries) } ?? 0
            guard alone * 2 <= share else { return nil }
            let words = Dictionary(grouping: places, by: \.word).max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }!
            return Move(word: words.key, at: words.value[0].at, missed: places.count, seen: seen[pair] ?? 0)
        }
        var need: [(id: String, much: Double)] = []
        for (id, one) in keys where one.missed >= keyMissed || slow[id]! >= keySlow {
            let share = Double(one.missed) / Double(one.tries)
            need.append((id, share + slow[id]!))
        }
        need.sort { $0.much == $1.much ? $0.id < $1.id : $0.much > $1.much }
        let worst = moves.sorted { $0.missed == $1.missed ? $0.pair < $1.pair : $0.missed > $1.missed }
        guard var mixup = mixup(lately?.filter { $0.taught != true } ?? tries, items: items) else { return Focus(moves: Array(worst.prefix(movesAtOnce)), keys: need.prefix(keysAtOnce).map(\.id)) }
        // What is missed on the way to either letter is the mix-up again.
        let own = worst.filter { mixup.letters.contains(String($0.pair.suffix(1))) }
        (mixup.piece, mixup.word) = (own.first?.pair, own.first?.word)
        return Focus(moves: Array(worst.filter { move in !own.contains(move) }.prefix(movesAtOnce)),
                     keys: need.map(\.id).filter { id in !mixup.letters.contains(String(id.suffix(1)).lowercased()) }.prefix(keysAtOnce).map { $0 }, mixup: mixup)
    }

    /// The letters of a word or piece and their keys, without the Space that ends a word.
    private static func typed(_ id: String, items: [String: Item], trials trial: Trial) -> (word: String, keys: [String])? {
        if let item = items[id] { return item.word.map { ($0, item.keys) } }
        guard let word = [piecePrefix, "word ", "sentence "].first(where: id.hasPrefix).map({ String(id.dropFirst($0.count)) }), let keys = trial.pressed, keys.count >= word.count else { return nil }
        return (word, keys)
    }

    static let piecePrefix = "piece "

    /// What is asked for mixed-up letters over a lesson, to be drawn from at random: each alone, many different words with any of them, and a little of
    /// the piece and word they were missed in.
    static func deck(_ mixup: Mixup, items: [Item]) -> [Item] {
        let keys = Dictionary(items.filter { $0.word == nil && $0.prompt.count == 1 }.map { (Character($0.prompt.lowercased()), $0.keys[0]) }, uniquingKeysWith: { first, _ in first })
        let space = items.first { $0.prompt == "Space" }?.keys ?? []
        func item(_ text: String, whole: Bool) -> Item? {
            let places = text.compactMap { keys[$0] }
            return places.count == text.count ? Item(id: (whole ? "word " : piecePrefix) + text, prompt: text, keys: places + (whole ? space : []), word: text) : nil
        }
        let alone = items.filter { $0.word == nil && mixup.letters.contains($0.prompt.lowercased()) }.flatMap { Array(repeating: $0, count: 18 / mixup.letters.count) }
        // As many words for the one as for the other, and those with more than one of them.
        let known = items.compactMap { $0.id.hasPrefix("word ") ? $0.word : nil }.filter { !commonWords.contains($0) && $0.allSatisfy(\.isLetter) && $0 == $0.lowercased() }
        let words = (commonWords + known).filter { $0 != mixup.word }.compactMap { item($0, whole: true) }, letters = mixup.letters.map { Character($0) }
        func holds(_ word: Item) -> [Character] { letters.filter { word.prompt.contains($0) } }
        let mixed = words.filter { holds($0).count > 1 }, own = letters.map { letter in words.filter { holds($0) == [letter] } }
        let each = min(24 / letters.count, own.map(\.count).min() ?? 0)
        func spread(_ from: [Item]) -> [Item] { each == 0 ? [] : (0 ..< each).map { from[$0 * from.count / each] } }
        return alone + mixed.prefix(4) + own.flatMap(spread)
            + (mixup.piece.flatMap { item($0, whole: false) }.map { Array(repeating: $0, count: 3) } ?? []) + (mixup.word.flatMap { item($0, whole: true) }.map { [$0, $0] } ?? [])
    }

    /// The pieces of one move in the order they are asked, and where it has come to. A slip goes back a piece.
    struct Ladder: Equatable, Sendable {
        /// Two letters, three, the word, then others.
        let pieces: [Item]
        /// Places in `pieces`.
        let order: [Int]
        /// The place of the word the move was missed in.
        private let whole: Int
        private(set) var step = 0
        private var shown = 0, wholes = 0
        var asked: Int { shown }
        /// However it goes, no more than this in one lesson, and the whole word no more than three times.
        static let most = 16, mostWholes = 3

        /// The words are asked by the ladder alone, not by the rest of practice as well.
        var words: Set<String> { Set(pieces.map(\.id)) }

        init?(_ move: Move, items: [Item]) {
            let keys = Dictionary(items.filter { $0.word == nil && $0.prompt.count == 1 }.map { (Character($0.prompt.lowercased()), $0.keys[0]) }, uniquingKeysWith: { first, _ in first })
            let letters = Array(move.word)
            guard move.at > 0, move.at < letters.count, let space = items.first(where: { $0.word == nil && $0.prompt == "Space" })?.keys else { return nil }
            func item(_ text: String, whole: Bool) -> Item? {
                let places = text.compactMap { keys[$0] }
                guard places.count == text.count else { return nil }
                return Item(id: (whole ? "word " : piecePrefix) + text, prompt: text, keys: places + (whole ? space : []), word: text)
            }
            // The third letter is the one after, for the move to lead somewhere; at the end of a word the one before.
            let three = move.at + 1 < letters.count ? move.at - 1 ... move.at + 1 : max(0, move.at - 2) ... move.at
            let others = commonWords.filter { $0 != move.word && $0.contains(move.pair) }.compactMap { item($0, whole: true) }.prefix(2)
            var pieces = [item(move.pair, whole: false)].compactMap { $0 }
            if three.count > 2, three.count < letters.count { pieces += [item(String(letters[three]), whole: false)].compactMap { $0 } }
            guard !pieces.isEmpty, let word = item(move.word, whole: true) else { return nil }
            let last = pieces.count
            pieces += [word] + others
            whole = last
            self.pieces = pieces
            var order = [0, 0, 0] + (last > 1 ? [1, 1] : []) + [last]
            if pieces.count > last + 1 { order.append(last + 1) }
            order += Array(0 ... last)
            if pieces.count > last + 2 { order.append(last + 2) }
            self.order = order
        }

        var current: Item? { step < order.count && shown < Self.most ? pieces[order[step]] : nil }

        mutating func done(clean: Bool) {
            guard current != nil else { return }
            shown += 1
            if order[step] == whole { wholes += 1 }
            if clean {
                step += 1
            } else if order[step] > 0 {
                // To the piece it grew from, and up again from there; another word grew from the first one's pieces.
                let before = order[..<step].last { $0 < order[step] && pieces[$0].id.hasPrefix(piecePrefix) }
                step = before.flatMap { piece in order[..<step].lastIndex(of: piece) } ?? step
            }
            while step < order.count, order[step] == whole, wholes >= Self.mostWholes { step += 1 }
        }
    }

    /// Everyday words for a move to be met in again. Each is only used once all its letters are taught.
    static let commonWords = [
        "paid", "wait", "air", "fair", "tail", "play", "apple", "please", "place", "plan", "plate", "help", "still", "small", "early", "easy", "read",
        "year", "water", "after", "other", "great", "right", "light", "three", "there", "where", "short", "shore", "story", "store", "first", "last",
        "fast", "list", "just", "long", "along", "large", "little", "while", "whole", "world", "work", "word", "would", "should", "could", "about",
        "out", "house", "four", "your", "good", "look", "took", "food", "door", "for", "white", "write", "quite", "quiet", "quick", "party", "part",
        "start", "stay", "today", "yesterday", "way", "away", "always", "say", "day", "lady", "ready", "people", "power", "paper", "per", "upper",
        "happy", "open", "hope", "type", "keep", "sleep", "week", "weeks", "like", "life", "file", "field", "filled", "full", "fall", "tall", "walk",
        "talk", "ask", "desk", "task", "glass", "class", "pass", "past", "post", "lost", "most", "true", "tree", "try", "dry", "are", "area", "idea",
        "real", "really", "well", "tell", "sell", "yellow", "follow", "allow", "show", "how", "now", "know", "old", "told", "gold", "hold", "said",
        "side", "wide", "ride", "decide", "did", "kid", "had", "head", "heard", "hard", "yard", "sugar", "usual", "sure", "figure", "half", "laugh",
        "though", "through", "thought", "together", "get", "got", "girl", "gift", "give", "live", "leave", "every", "very", "over", "never", "seven",
        "eight", "either", "their", "they", "eye", "eyes", "rest", "test", "best", "west", "must", "trust", "under", "sound", "found", "around",
        "ground",
    ]
}
