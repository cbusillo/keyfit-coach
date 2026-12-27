import Foundation

/// Everything the coach can run. Each waits for the person rather than a clock, and ends with one result and the next step.
public enum Activity: String, Codable, CaseIterable, Sendable {
    case lesson, shortLogi, shortSplit, logiTest, splitTest, wristCheck, compareShift, compareCommand, arrowsLogi, arrows

    public var title: String {
        switch self {
        case .lesson: "Lesson"
        case .shortLogi: "Short test, Logi"
        case .shortSplit: "Short test, split keyboard"
        case .logiTest: "Typing test, Logi"
        case .splitTest: "Typing test, split keyboard"
        case .wristCheck: "Wrist check"
        case .compareShift: "Compare Shift positions"
        case .compareCommand: "Compare Command positions"
        case .arrowsLogi: "Arrows, Logi"
        case .arrows: "Arrows, split keyboard"
        }
    }
}

extension Activity {
    /// The one thing it tests, which decides its screen (docs/design.md).
    public enum Tests: Sendable {
        /// How the hand moves: only the lit keys are shown, and they may change.
        case reach
        /// What is known: only what to do is said, and a key lights after a fair chance. Its keys never change.
        case memory
    }

    public var tests: Tests {
        switch self {
        case .lesson, .shortLogi, .shortSplit, .logiTest, .splitTest, .arrowsLogi, .arrows: .memory
        case .wristCheck, .compareShift, .compareCommand: .reach
        }
    }
}

/// The one thing to do next, and why.
public struct NextStep: Codable, Equatable, Sendable {
    /// nil only until the keyboard is known: a rest or the day's end is advice beside the button, never in its place.
    public var activity: Activity?
    public var title: String
    public var reason: String
    /// Beside Start, in a few words: what the next lesson is, and from when it is best. nil where the button says it already.
    public var quiet: String?

    public init(activity: Activity?, title: String, reason: String, quiet: String? = nil) {
        self.quiet = quiet
        self.activity = activity
        self.title = title
        self.reason = reason
    }
}

/// Picks the next step from what has been done: the old keyboard's test before practice, on three days for a baseline
/// and then weekly; short lessons with rests between; and an end to the day. Typists taught for an hour a day learned
/// most from each hour, and those taught longer finished in fewer days (Baddeley and Longman 1978), so six lessons, some 36
/// minutes, are well inside what still pays. The hour between them is for the hands, and is judgement.
public enum DayPlan {
    public static let lessonsADay = 6
    public static let restMinutes = 60.0
    public static let baselineDays = 3
    public static let retestDays = 7

    public struct Day: Sendable {
        public var nowMs: Double
        /// When each of today's lessons ended.
        public var lessonEndsMs: [Double]
        /// Days with a finished test on the old keyboard, and days since the last one, 0 for today.
        public var logiDays: Int
        public var sinceLogi: Int?
        /// The level being worked, and whether every letter has been taught.
        public var level: String?
        public var lettersTaught: Bool
        public var sinceSplit: Int?
        /// Whether the letters of the short test are known, and days since it was last taken on each keyboard.
        public var shortReady = false
        public var sinceShortLogi: Int?
        public var sinceShortSplit: Int?

        public init(nowMs: Double, lessonEndsMs: [Double], logiDays: Int, sinceLogi: Int?, level: String?, lettersTaught: Bool, sinceSplit: Int?) {
            self.nowMs = nowMs
            self.lessonEndsMs = lessonEndsMs
            self.logiDays = logiDays
            self.sinceLogi = sinceLogi
            self.level = level
            self.lettersTaught = lettersTaught
            self.sinceSplit = sinceSplit
        }
    }

    public static func next(_ day: Day) -> NextStep {
        let lessons = day.lessonEndsMs.count
        let title = day.level.map { "\($0) lesson" } ?? "Lesson", what = day.level?.replacing("letter row", with: "row") ?? "Lesson"
        // Tests come before practice, so tired or warmed-up hands do not change them.
        if lessons == 0 {
            if day.sinceLogi != 0, day.logiDays < baselineDays || (day.sinceLogi ?? retestDays) >= retestDays {
                return NextStep(activity: .logiTest, title: Activity.logiTest.title, reason: "About 3 minutes, before you practice.")
            }
            if day.shortReady, !day.lettersTaught {
                // The new keyboard first, before the old one's habits are warm.
                for (since, activity) in [(day.sinceShortSplit, Activity.shortSplit), (day.sinceShortLogi, .shortLogi)] where (since ?? retestDays) >= retestDays {
                    return NextStep(activity: activity, title: activity.title, reason: "Once a week, on both keyboards.")
                }
            }
            if day.lettersTaught, (day.sinceSplit ?? retestDays) >= retestDays {
                return NextStep(activity: .splitTest, title: Activity.splitTest.title, reason: "Once a week, to compare with the Logi.")
            }
        }
        if lessons >= lessonsADay {
            return NextStep(activity: .lesson, title: title, reason: "\(lessons) lessons done today. The next is best tomorrow.", quiet: "\(what), best tomorrow")
        }
        if let last = day.lessonEndsMs.max(), day.nowMs - last < restMinutes * 60000 {
            let best = Date(timeIntervalSince1970: last / 1000 + restMinutes * 60)
            // Once a day, and only with every letter shown. Nothing of it is followed or kept.
            let real = day.lettersTaught && lessons == 1 ? " Until then, type something real on the split keyboard for 5 minutes." : "", time = best.formatted(date: .omitted, time: .shortened)
            return NextStep(activity: .lesson, title: title, reason: "Best after \(time)." + real,
                            quiet: "\(what), after \(time)" + (real.isEmpty ? "" : ". Until then, 5 minutes of real typing"))
        }
        return NextStep(activity: .lesson, title: title,
                        reason: "Lesson \(lessons + 1) of up to \(lessonsADay). " + (lessons == 0 ? "Wear the headset for this one." : "No headset needed."), quiet: what)
    }
}
