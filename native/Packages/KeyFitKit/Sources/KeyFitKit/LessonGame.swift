import Foundation

/// The lessons' game layer (cbusillo/keyfit-coach#32): a set score, personal bests, a daily streak, the stages as
/// levels, and an end-of-set line naming what improved. All of it comes from real progress. Accuracy comes first:
/// a wrong key scores nothing, and the score is a share of tries, so typing faster for more tries does not raise it.
extension Lessons {
    /// The set's score out of 100: each try after the warm-up counts 1 when its first key beat the glow with no wrong
    /// key, a half when clean but after the glow, nothing with a wrong key. nil before any scored try.
    public static func score(_ trials: [Trial]) -> Int? {
        let scored = trials.filter { $0.block != "warm-up" }
        guard !scored.isEmpty else { return nil }
        let points = scored.reduce(0.0) { $0 + points($1) }
        return Int((100 * points / Double(scored.count)).rounded())
    }

    /// Fewer keys and words than this in common say too little about two sets.
    static let enoughShared = 8

    /// Two sets on the keys and words tried in both, each counted once however often it came up: new letters make a set's own score
    /// lower, and practice repeats the hard ones, so those scores do not compare. A word with a slip scores nothing whether or not the
    /// slip had to be erased, so this holds across that rule too; speed does not. nil when too little is shared,
    /// or when the lights came by different rules: a slower light is easier to beat, so the same typing scores higher.
    public static func onTheSame(_ now: [Trial], _ before: [Trial]) -> (now: Int, before: Int)? {
        guard Set((now + before).map { $0.light ?? .growing }).count == 1 else { return nil }
        let sets = [now, before].map { Dictionary(grouping: $0.filter { $0.block != "warm-up" }, by: \.item) }
        let shared = sets[0].keys.filter { sets[1][$0] != nil }
        guard shared.count >= enoughShared else { return nil }
        let scores = sets.map { set in
            Int((shared.map { item in
                let tries = set[item]!
                return 100 * tries.reduce(0.0) { $0 + points($1) } / Double(tries.count)
            }.reduce(0, +) / Double(shared.count)).rounded())
        }
        return (scores[0], scores[1])
    }

    private static func points(_ trial: Trial) -> Double { trial.beforeGlow ? 1 : trial.wrong.isEmpty ? 0.5 : 0 }

    /// Where the learner is: the last open stage is the level being worked, with how many of its items are learned.
    public struct Level: Equatable, Sendable {
        public var number: Int
        public var count: Int
        public var name: String
        public var learned: Int
        public var items: Int
        /// The stage that opens when this one is learned; nil at the last level.
        public var next: String?

        public var line: String {
            let head = "Level \(number) of \(count): \(name)"
            guard let next else { return "\(head), \(learned) of \(items) learned" }
            return "\(head). Next: \(next), \(learned) of \(items) learned"
        }
    }

    public static func level(_ stages: [Stage], progress: [String: Progress]) -> Level? {
        guard !stages.isEmpty else { return nil }
        let open = openStages(stages, progress: progress)
        let stage = stages[open - 1]
        return Level(number: open, count: stages.count, name: stage.name,
                     learned: stage.items.filter { learned(progress[$0.id]) }.count, items: stage.items.count,
                     next: open < stages.count ? stages[open].name : nil)
    }

    /// What is kept across sets for the game. Scores are not: two are compared from their tries (onTheSame).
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
        run.block == "practice" || (run.done && run.trials.contains { $0.block == "measure" })
    }

    /// What a finished set shows: its score and the one thing most worth knowing, with the rest behind Details.
    public struct Result: Codable, Equatable, Sendable {
        public var score: Int?
        public var headline: String
        public var details: [String]
    }

    /// Slips on one key or word before it is named as the thing to work on.
    static let slipsWorthNaming = 3

    /// The headline is the first of these that happened: a new level, something learned, the same keys and words going better, one that
    /// needs work.
    public static func result(_ trials: [Trial], same: (now: Int, before: Int)?, newBests: [(id: String, ms: Double)],
                              newlyLearned: [String], levelUp: String?, prompt: (String) -> String) -> Result {
        let score = score(trials)
        let tries = Dictionary(grouping: trials, by: \.item).map { (item: $0.key, slips: $0.value.count { !$0.wrong.isEmpty }, of: $0.value.count) }
        let hardest = tries.filter { $0.slips >= slipsWorthNaming }.max { ($0.slips, $1.item) < ($1.slips, $0.item) }
        let learned = newlyLearned.map(prompt), better = same.map { $0.now > $0.before } ?? false
        let headline: String
        if let levelUp {
            headline = "New level: \(levelUp)."
        } else if !learned.isEmpty {
            headline = "You learned " + (learned.count > 4 ? "\(learned.count) new keys and words." : learned.formatted(.list(type: .and)) + ".")
        } else if better {
            headline = "Better than last time on the same keys and words."
        } else if let hardest {
            headline = "\(prompt(hardest.item)) needs some practice."
        } else {
            headline = "A steady lesson."
        }
        var details: [String] = []
        if let same { details.append("Same keys and words as last time: \(same.now), " + (same.now == same.before ? "no change." : "\(better ? "up" : "down") from \(same.before).")) }
        if !learned.isEmpty { details.append("Learned: " + learned.joined(separator: ", ") + ".") }
        if let hardest { details.append("Most slips: \(prompt(hardest.item)), \(hardest.slips) of \(hardest.of) tries.") }
        let bests = Set(newBests.map(\.id)).count
        if bests > 0 { details.append("\(bests) new best\(bests == 1 ? "" : "s").") }
        return Result(score: score, headline: headline, details: details)
    }
}

extension Lessons {
    /// Parts a file of one JSON object a line into what stays and what belongs to `session`. A line that cannot be read stays.
    public static func setAside(_ text: String, session: String) -> (kept: String, aside: String) {
        struct Line: Decodable { var session: String? }
        var kept = "", aside = ""
        for line in text.split(separator: "\n") {
            if (try? JSONDecoder().decode(Line.self, from: Data(line.utf8)))?.session == session { aside += line + "\n" } else { kept += line + "\n" }
        }
        return (kept, aside)
    }
}
