import Foundation

/// What six minutes hold, by how far someone has come (cbusillo/keyfit-coach#32). A trained typist knows the letter order already, so the letters are
/// passed quickly and ordinary sentences take over. The shares are judgement, to be judged by the short typing test each week.
extension Lessons {
    public enum Course: String, Codable, Sendable {
        /// The first two letter rows, as single keys and words.
        case firstRows
        /// The bottom row comes in, a few keys a lesson.
        case bottomRow
        /// Every letter has been shown: mostly sentences.
        case allShown
        /// Sentences go well: nearly all sentences.
        case sentences

        /// Seconds of each part; what was missed gets the rest of the set.
        var shares: (warmUp: Double, newKeys: Double, sentences: Double) {
            switch self {
            case .firstRows: (warmUpSeconds, 0, 0)
            case .bottomRow: (warmUpSeconds, 120, 60)
            case .allShown: (30, 0, 180)
            case .sentences: (30, 0, 270)
            }
        }
    }

    /// What a set is made from.
    public struct Plan: Sendable {
        public var course: Course
        /// Everything that may be asked in warm-up, measured block and practice.
        public var items: [Item]
        /// This lesson's new keys, in the order they come in.
        public var newKeys: [Item] = []
        /// Words with those keys and otherwise only known letters.
        public var newWords: [Item] = []
        public var sentences: [Item] = []
    }

    /// The bottom row a few keys at a time. The next ones come whether or not these are perfect yet.
    static let newKeyGroups = [["z", "x", "c", "v"], ["b", "n", "m"], [",", ".", "/"], ["'", "Enter", "Tab", "Esc"]]
    /// Fewer everyday sentences than this can be typed yet: those of the first two rows are taken.
    static let enoughSentences = 20
    /// How often a new key comes by itself in the lesson that brings it in, its two showings among them. After that it comes in words.
    static let aloneAtMost = 6
    /// Used this often, alone or in words, a new key has been brought in, and the sentences get the time that is left.
    static let usedEnough = 12
    /// The share of the first two rows' letters that have to go well before the bottom row comes in.
    static let rowsReady = 0.8
    /// Sentences go well at this accuracy in so many lessons running.
    static let sentencesWell = (accuracy: 0.95, lessons: 3)

    private static func single(_ label: String, in stages: [Stage]) -> Item? { stages.lazy.flatMap(\.items).first { $0.word == nil && $0.prompt == label } }

    /// `speeds`: the lessons so far, oldest first.
    public static func course(_ stages: [Stage], progress: [String: Progress], speeds: [Speed] = []) -> Course {
        let rows = "qwertyuiopasdfghjkl".compactMap { single(String($0), in: stages) }
        guard !rows.isEmpty, rows.allSatisfy({ progress[$0.id] != nil }), Double(rows.count { goingWell(progress[$0.id]) }) >= rowsReady * Double(rows.count) else { return .firstRows }
        let bottom = newKeyGroups.flatMap { $0 }.compactMap { single($0, in: stages) }
        // Shown, and once answered from memory.
        guard bottom.allSatisfy({ progress[$0.id]?.recent.contains(true) == true }) else { return .bottomRow }
        let last = speeds.compactMap(\.sentences).suffix(sentencesWell.lessons)
        return last.count == sentencesWell.lessons && last.allSatisfy { $0 >= sentencesWell.accuracy } ? .sentences : .allShown
    }

    public static func plan(_ stages: [Stage], progress: [String: Progress], speeds: [Speed] = []) -> Plan {
        let course = course(stages, progress: progress, speeds: speeds)
        guard course != .firstRows else { return Plan(course: course, items: stages.prefix(openStages(stages, progress: progress)).flatMap(\.items)) }
        let bottom = Set(newKeyGroups.flatMap { $0 })
        func met(_ item: Item) -> Bool { progress[item.id] != nil }
        let all = stages.flatMap(\.items), singles = all.filter { $0.word == nil }
        var plan = Plan(course: course, items: [])
        if course == .bottomRow {
            let groups = newKeyGroups.map { $0.compactMap { single($0, in: stages) } }
            // Those shown before and never yet recalled, then the next ones.
            plan.newKeys = groups.flatMap { $0 }.filter { met($0) && !progress[$0.id]!.recent.contains(true) } + (groups.first { $0.contains { !met($0) } } ?? []).filter { !met($0) }
        }
        let known = singles.filter { !bottom.contains($0.prompt) || met($0) }, fresh = Set(plan.newKeys.map(\.id))
        let taught = (known + plan.newKeys).reduce(into: [Character: String]()) { if $1.prompt.count == 1 { $0[Character($1.prompt.lowercased())] = $1.keys[0] } }
        let space = single("Space", in: stages)?.keys ?? []
        func whole(_ text: String, kind: String, ends: Bool) -> Item? {
            var capitals: Set<Int> = []
            let keys = text.enumerated().compactMap { i, character -> String? in
                if character == " " { return space.first }
                if character == "?" || character.isUppercase { capitals.insert(i) }
                return taught[character == "?" ? "/" : Character(character.lowercased())]
            }
            guard keys.count == text.count else { return nil }
            return Item(id: "\(kind) \(text)", prompt: text, keys: keys + (ends ? space : []), word: text, capitals: capitals.isEmpty ? nil : capitals)
        }
        plan.items = known.filter { !fresh.contains($0.id) } + all.filter { $0.word != nil && $0.keys.allSatisfy(Set(known.flatMap(\.keys)).contains) }
        let letters = Set(plan.newKeys.compactMap { $0.prompt.count == 1 ? Character($0.prompt) : nil })
        // A mark never comes alone in real typing: it ends a word, or stands inside one.
        let ended = letters.intersection(",.").sorted().flatMap { mark in bottomRowWords.map { $0 + String(mark) } }
        plan.newWords = letters.isEmpty ? [] : (bottomRowWords + ended + markedWords).filter { !letters.isDisjoint(with: $0) }.compactMap { whole($0, kind: "word", ends: true) }
        // Letters shown in the last lessons stay in use, in words and in sentences.
        let some = bottomRowWords.enumerated().filter { $0.offset % 12 == 0 }.map(\.element)
        let kept = (bottomRowWords + some.map { $0 + "," } + some.map { $0 + "." } + markedWords).compactMap { whole($0, kind: "word", ends: true) }
            .filter { Set($0.keys).isDisjoint(with: plan.newKeys.flatMap(\.keys)) }
        var used: Set<String> = []
        plan.items = (plan.items + kept).filter { used.insert($0.id).inserted }
        let everyday = everydaySentences.compactMap { whole($0, kind: "sentence", ends: false) }.filter { Set($0.keys).isDisjoint(with: plan.newKeys.flatMap(\.keys)) }
        plan.sentences = everyday.count >= enoughSentences ? everyday : firstRowsSentences.compactMap { whole($0, kind: "sentence", ends: false) }
        return plan
    }
}
