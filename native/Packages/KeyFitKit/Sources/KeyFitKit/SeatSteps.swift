import Foundation

/// How one lesson went, one line of `posture-lessons.jsonl`.
public struct SeatLesson: Codable, Equatable, Sendable {
    /// Of the looks where a part could be told, the share where it was off: the head past the lesson's limit, the others past their own.
    public var off: [String: Double]
    /// The share with the head within 5 degrees of over the shoulder.
    public var headOver: Double
    /// It went back a step on the way.
    public var wentBack: Bool
    public var looks: Int
    /// When it ended, as it is written in the file; nil in lessons from before it was read.
    public var at: String?
    /// Standing is another position, with steps of its own.
    public var standing: Bool?

    public init(off: [String: Double], headOver: Double, wentBack: Bool, looks: Int, at: String? = nil) {
        (self.off, self.headOver, self.wentBack, self.looks, self.at) = (off, headOver, wentBack, looks, at)
    }

    var date: Date? { at.flatMap { try? Date($0, strategy: .iso8601) } }
}

/// The figure in a lesson teaches one part at a time and then falls silent, so what stays is how it feels and not the light. It waits
/// longer with each step; its limit never widens, or going back would show less just when more is needed. All of it follows from the lessons saved, so one
/// that is taken back leaves no trace. The live picture does not fade.
public struct SeatSteps: Equatable, Sendable {
    /// Degrees ahead of the shoulder. Much wider, it would hardly ever show, and teach nothing.
    public static let headLimit = 8.0
    static let waits = [3000.0, 10_000, 30_000]
    /// Judgement: this little off, in so many lessons running, is a step forward; this much, one back.
    static let little = 0.10, much = 0.25, running = 3
    /// Within a lesson, over about two minutes: a wait that hides a real slip is given up at once.
    static let slipLooks = 60
    /// Fewer looks than this tell nothing of a lesson.
    static let enough = 60

    public private(set) var part = SeatFix.headBack
    /// From 0.
    public private(set) var step = 0
    private var good = 0
    /// Parts that hold without the light, since when, and how much they were off then. That a cue which has gone quiet has changed anything for good is not
    /// shown by any study found, so it is looked at again.
    private var quiet: [SeatFix: (since: Date, off: Double)] = [:]
    /// A week on; as many lessons as it took to go quiet; and off this much more often than then.
    static let laterDays = 7.0, slipped = 0.10

    public var waitMs: Double { Self.waits[step] }

    public init(_ lessons: [SeatLesson] = []) {
        for (i, lesson) in lessons.enumerated() {
            if let returned = slippedBack(lessons[...i]) {
                (part, step, good) = (returned, 0, 0)
                quiet[returned] = nil
                continue
            }
            let off = lesson.off[part.rawValue] ?? 0
            if lesson.wentBack || off > Self.much {
                back()
                continue
            }
            good = off <= Self.little ? good + 1 : 0
            guard good >= Self.running else { continue }
            good = 0
            if step < Self.waits.count - 1 {
                step += 1
            } else if let next = Self.worst(lessons[max(0, i + 1 - Self.running) ... i]), next != part {
                // It holds without the light: on to what was off most in the same lessons.
                if let date = lesson.date { quiet[part] = (date, Self.usual(part, lessons[max(0, i + 1 - Self.running) ... i])) }
                (part, step) = (next, 0)
            }
        }
    }

    private static func usual(_ fix: SeatFix, _ lessons: ArraySlice<SeatLesson>) -> Double { lessons.map { $0.off[fix.rawValue] ?? 0 }.sorted()[lessons.count / 2] }

    /// A quiet part that is off clearly more, a week or more after it went quiet.
    private func slippedBack(_ lessons: ArraySlice<SeatLesson>) -> SeatFix? {
        for fix in SeatFix.allCases {
            guard let was = quiet[fix] else { continue }
            let later = lessons.filter { $0.date.map { $0.timeIntervalSince(was.since) >= Self.laterDays * 86400 } ?? false }.suffix(Self.running)
            if later.count == Self.running, Self.usual(fix, later) > was.off + Self.slipped { return fix }
        }
        return nil
    }

    public static func == (a: SeatSteps, b: SeatSteps) -> Bool { a.part == b.part && a.step == b.step && a.good == b.good }

    public mutating func back() { (step, good) = (max(0, step - 1), 0) }

    private static func worst(_ lessons: ArraySlice<SeatLesson>) -> SeatFix? {
        SeatFix.allCases.map { fix in (fix, lessons.map { $0.off[fix.rawValue] ?? 0 }.sorted()[lessons.count / 2]) }.filter { $0.1 > little }.max { $0.1 < $1.1 }?.0
    }

    /// Counts a lesson as it goes.
    public struct Tally: Sendable {
        private var heads: [Double] = []
        private var hidden = 0
        private var others: [SeatFix: (off: Int, of: Int)] = [:]
        private var latest: [Bool] = []
        public private(set) var wentBack = false

        public init() {}

        /// `head`: degrees, nil when the ear is not in sight; `off`: what SeatJudge says. True when the part being learned has slipped for good, once a lesson.
        public mutating func add(head: Double?, off: [SeatFix: Double], steps: SeatSteps) -> Bool {
            if let head { heads.append(head) } else { hidden += 1 }
            for (fix, value) in off where fix != .headBack { others[fix] = ((others[fix]?.off ?? 0) + (value >= 1 ? 1 : 0), (others[fix]?.of ?? 0) + 1) }
            guard let now = steps.part == .headBack ? head.map({ $0 > SeatSteps.headLimit }) : off[steps.part].map({ $0 >= 1 }) else { return false }
            latest = (latest + [now]).suffix(SeatSteps.slipLooks)
            guard !wentBack, latest.count == SeatSteps.slipLooks, Double(latest.count { $0 }) > SeatSteps.much * Double(latest.count) else { return false }
            wentBack = true
            return true
        }

        /// Too little of the head could be told, and most of the time because the ear was not in sight.
        public var hidesEar: Bool { lesson == nil && hidden >= SeatSteps.enough && hidden > heads.count }

        /// nil when too little was seen.
        public var lesson: SeatLesson? {
            guard heads.count >= SeatSteps.enough else { return nil }
            func share(_ limit: Double) -> Double { Double(heads.count { $0 > limit }) / Double(heads.count) }
            var off = others.mapValues { Double($0.off) / Double($0.of) }
            off[.headBack] = share(SeatSteps.headLimit)
            return SeatLesson(off: Dictionary(uniqueKeysWithValues: off.map { ($0.key.rawValue, $0.value) }), headOver: 1 - share(SeatMarks.Part.head.limits.upperBound), wentBack: wentBack, looks: heads.count)
        }
    }
}
