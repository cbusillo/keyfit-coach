import Foundation

/// The lessons' game layer (cbusillo/keyfit-coach#32): speed and accuracy, personal bests, a daily streak, the stages as
/// levels, and what a finished lesson shows. All of it comes from real progress, and none of it depends on when the light comes.
extension Lessons {
    /// One finished lesson in the graph. Speed and accuracy are worked out as the typing test's are (TypingTest.Result), so the old keyboard's
    /// speed can stand beside them.
    public struct Speed: Codable, Equatable, Sendable {
        public var session: String?
        public var endedMs: Double
        public var wpm: Double?
        public var accuracy: Double
        /// The share right within sentences; nil in a lesson without enough of them.
        public var sentences: Double?
        public var standing: Bool?
        /// The sentences were ordinary ones, with capitals and marks. Those of the first two rows are easier.
        public var everyday: Bool?

        /// Only like stands beside like: the same kind of sentences, and standing beside standing.
        func compares(with other: Speed) -> Bool {
            (sentences == nil) == (other.sentences == nil) && (everyday == true) == (other.everyday == true) && (standing == true) == (other.standing == true)
        }

        public init(session: String?, endedMs: Double, wpm: Double?, accuracy: Double) {
            self.session = session
            self.endedMs = endedMs
            self.wpm = wpm
            self.accuracy = accuracy
        }
    }

    /// Fewer words than this give no speed.
    static let enoughWords = 10

    /// Words a minute over the words of a lesson, time spent fixing included: five characters to a word, pieces of words left out, and those with no hurry, each from its first key to its last.
    public static func wordsPerMinute(_ all: [Trial]) -> Double? {
        // Once there are sentences they say it alone, as in the typing test.
        let sentences = all.filter { $0.item.hasPrefix("sentence ") }, trials = sentenceAccuracy(all) == nil ? all : sentences
        let words = trials.filter { $0.taught != true && !$0.item.hasPrefix(piecePrefix) && $0.unhurried != true }.compactMap { trial -> (characters: Int, ms: Double)? in
            guard let first = trial.firstMacMs, let keys = trial.pressed?.count, keys > 1 else { return nil }
            return (keys - 1, trial.doneMacMs - first)
        }
        let ms = words.map(\.ms).reduce(0, +)
        guard words.count >= enoughWords || trials.count == sentences.count && !sentences.isEmpty, ms > 0 else { return nil }
        return Double(words.map(\.characters).reduce(0, +)) / 5 / (ms / 60000)
    }

    /// Of what was typed in sentences, the share that was right; nil for fewer than some ten words of them.
    public static func sentenceAccuracy(_ trials: [Trial]) -> Double? {
        let sentences = trials.filter { $0.item.hasPrefix("sentence ") }
        return sentences.compactMap(\.pressed?.count).reduce(0, +) >= 50 ? accuracy(sentences) : nil
    }

    static let newFor = 3

    /// Whether the sentences typed were ordinary ones; nil without any.
    public static func everyday(_ trials: [Trial]) -> Bool? {
        let typed = trials.filter { $0.item.hasPrefix("sentence ") }.map { String($0.item.dropFirst(9)) }
        return typed.isEmpty ? nil : typed.count { firstRowsSentences.contains($0) } * 2 < typed.count
    }

    /// Of everything typed, the share that was right. nil before anything was.
    public static func accuracy(_ all: [Trial]) -> Double? {
        let trials = all.filter { $0.taught != true }
        let right = trials.compactMap(\.pressed?.count).reduce(0, +), wrong = trials.map(\.wrong.count).reduce(0, +)
        return right + wrong > 0 ? Double(right) / Double(right + wrong) : nil
    }

    /// The keys missed most, at most three: each more than once, and more than one time in twenty.
    public static func missedMost(_ all: [Trial]) -> [String] {
        let trials = all.filter { $0.taught != true }
        let missed = Dictionary(grouping: trials.flatMap { $0.missed ?? [] }) { $0 }.mapValues(\.count)
        let right = Dictionary(grouping: trials.flatMap { $0.pressed ?? [] }) { $0 }.mapValues(\.count)
        return Array(missed.filter { $0.value > 1 && Double($0.value) > 0.05 * Double($0.value + (right[$0.key] ?? 0)) }
            .sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key).prefix(3))
    }

    /// Where the learner is: the last open stage is the level being worked, with how many of its items go well, which is what opens the next.
    public struct Level: Equatable, Sendable {
        public var number: Int
        public var count: Int
        public var name: String
        public var learned: Int
        public var items: Int
        /// The stage that opens once all of this one goes well; nil at the last level.
        public var next: String?

        public var line: String {
            let head = "Level \(number) of \(count): \(name)"
            guard let next else { return "\(head), \(learned) of \(items) going well" }
            return "\(head). Next: \(next), \(learned) of \(items) going well"
        }
    }

    public static func level(_ stages: [Stage], progress: [String: Progress]) -> Level? {
        guard !stages.isEmpty else { return nil }
        let open = openStages(stages, progress: progress)
        let stage = stages[open - 1]
        return Level(number: open, count: stages.count, name: stage.name,
                     learned: stage.items.filter { goingWell(progress[$0.id]) }.count, items: stage.items.count,
                     next: open < stages.count ? stages[open].name : nil)
    }

    /// What is kept across sets for the game.
    public struct Record: Codable, Equatable, Sendable {
        public var streakDays = 0
        public var streakDay: String?
        /// When the latest sets ended, for the day's plan.
        public var finishedMs: [Double]?

        public init() {}

        /// A day counts once a set gets through its measured block. Missing a day starts the streak again at the next
        /// counted day; nothing is taken away for a short or stopped set.
        public mutating func count(day: String) {
            guard streakDay != day else { return }
            streakDays = streakDay == Lessons.dayBefore(day) ? streakDays + 1 : 1
            streakDay = day
        }

        public var streakLine: String? {
            streakDays > 0 ? "\(streakDays) day\(streakDays == 1 ? "" : "s") in a row" : nil
        }
    }

    /// "2026-12-08" → "2026-12-07".
    public static func dayBefore(_ day: String) -> String? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyy-MM-dd"
        return format.date(from: day).map { format.string(from: $0.addingTimeInterval(-86_400)) }
    }

    /// Whether the set got through its measured block, so the day counts toward the streak.
    public static func measured(_ run: Run) -> Bool {
        !["warm-up", "measure"].contains(run.block) || (run.done && run.trials.contains { $0.block == "measure" })
    }

    /// What a finished lesson shows: speed, accuracy, the lessons before it, and the keys missed most, with the rest behind Details.
    public struct Result: Codable, Equatable, Sendable {
        /// This lesson's last.
        public var speeds: [Speed]
        /// The old keyboard's speed; nil before its test.
        public var goal: Double?
        public var missedMost: [String]
        public var details: [String]
        /// Why the graph has begun again.
        public var newLine: String?
        /// The share of the time the head was over the shoulder, and in the lesson before; nil when it could not be told.
        public var headOver: Double?
        public var headOverBefore: Double?
        /// The camera at the side could not see how they sat.
        public var postureUnseen: Bool?
        /// The ear was behind hair, so nothing is said of the head.
        public var hidEar: Bool?
        /// Suggested once, after several lessons in one position.
        public var position: String?
        /// How often the head went down to the keys; nil when it could not be told.
        public var lookedDown: Int?
        /// The wrong finger used most, in a few words; nil when there was none to speak of, or it could not be told.
        public var wrongFinger: String?
    }

    /// After every third lesson in a row in the same position on one day. Not between, so it is said and then left alone.
    public static func otherPosition(_ speeds: [Speed], calendar: Calendar = .current) -> String? {
        guard let last = speeds.last, let standing = last.standing else { return nil }
        func day(_ speed: Speed) -> Date { calendar.startOfDay(for: Date(timeIntervalSince1970: speed.endedMs / 1000)) }
        let row = speeds.reversed().prefix { $0.standing == standing && day($0) == day(last) }.count
        return row > 0 && row % 3 == 0 ? "Try the next one \(standing ? "sitting" : "standing")" : nil
    }

    public static func result(_ trials: [Trial], speeds: [Speed], goal: Double?, newBests: [(id: String, ms: Double)],
                              newlyLearned: [String], levelUp: String?, prompt: (String) -> String) -> Result {
        let hardest = Dictionary(grouping: trials, by: \.item).map { (item: $0.key, slips: $0.value.count { !$0.wrong.isEmpty }, of: $0.value.count) }
            .filter { $0.slips > 1 }.max { ($0.slips, $1.item) < ($1.slips, $0.item) }
        var details: [String] = []
        if let levelUp { details.append("New level: \(levelUp)") }
        if !newlyLearned.isEmpty { details.append("Learned: " + newlyLearned.map(prompt).joined(separator: ", ")) }
        if let hardest { details.append("Most slips: \(prompt(hardest.item)), \(hardest.slips) of \(hardest.of)") }
        let bests = Set(newBests.map(\.id)).count
        if bests > 0 { details.append("New bests: \(bests)") }
        if speeds.last?.wpm != nil { details.append(speeds.last?.sentences == nil ? "WPM here is from single words, each from its first letter to its space. The Logi's is from whole sentences." : "WPM is from the sentences.") }
        let alike = speeds.last.map { last in speeds.filter { $0.compares(with: last) } } ?? []
        var result = Result(speeds: alike, goal: goal, missedMost: missedMost(trials), details: details)
        // A new line in the graph would else look like everything before it had been lost.
        if speeds.last?.everyday == true, alike.count <= newFor, speeds.contains(where: { $0.everyday != true }) { result.newLine = "New graph: ordinary sentences" }
        return result
    }
}

extension Lessons {
    /// Parts a file of one JSON object a line into what stays and what belongs to one lesson. A line that cannot be read stays.
    public static func setAside(_ text: String, lesson: String) -> (kept: String, aside: String) {
        struct Line: Decodable { var lesson: String? }
        var kept = "", aside = ""
        for line in text.split(separator: "\n") {
            if (try? JSONDecoder().decode(Line.self, from: Data(line.utf8)))?.lesson == lesson { aside += line + "\n" } else { kept += line + "\n" }
        }
        return (kept, aside)
    }
}
