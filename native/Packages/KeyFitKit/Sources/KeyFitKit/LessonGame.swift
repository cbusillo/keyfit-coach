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
    /// slip had to be erased, so this holds across that rule too; speed does not. nil when too little is shared.
    public static func onTheSame(_ now: [Trial], _ before: [Trial]) -> (now: Int, before: Int)? {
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

    /// The finger the headset saw only becomes a gentle note, and only when it differs and the headset is fairly sure:
    /// the call is not proven yet, so it never changes the score, a best or the glow.
    public static let fingerNoteConfidence = 0.7

    public static func fingerNote(_ trial: Trial) -> String? {
        guard let meant = trial.finger, let seen = trial.fingerSeen, seen != meant,
              (trial.fingerConfidence ?? 0) >= fingerNoteConfidence else { return nil }
        return "The headset thinks your \(seen) finger pressed that; it's meant for your \(meant) (still checking this)"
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

    /// The end-of-set line: what improved, from the score, new bests, newly learned items and a new level.
    public static func improved(score: Int?, same: (now: Int, before: Int)?, newBests: [(id: String, ms: Double)],
                                newlyLearned: [String], levelUp: String?, prompt: (String) -> String) -> String {
        var parts: [String] = []
        if let score { parts.append("Score \(score)") }
        if let same {
            parts.append("Same keys and words as last time: \(same.now), "
                + (same.now == same.before ? "no change" : "\(same.now > same.before ? "up" : "down") from \(same.before)"))
        }
        if let levelUp { parts.append("Level up: \(levelUp) is open") }
        if !newlyLearned.isEmpty { parts.append("Learned: " + newlyLearned.map(prompt).joined(separator: ", ")) }
        var seen = Set<String>()
        let bests = newBests.map(\.id).filter { seen.insert($0).inserted }.count
        if bests > 0 { parts.append("\(bests) new best\(bests == 1 ? "" : "s")") }
        if parts.count <= (same == nil ? 1 : 2) { parts.append("A steady set") }
        return parts.joined(separator: ". ") + "."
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
