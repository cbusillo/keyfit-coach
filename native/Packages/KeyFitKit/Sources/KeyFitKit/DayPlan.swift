import Foundation

/// Everything the coach can run. Each starts the same way (its name, what to do, a short countdown), and ends with one
/// result and the next step.
public enum Activity: String, Codable, CaseIterable, Sendable {
    case lesson, logiTest, splitTest, wristCheck, compareShift, compareCommand

    public var title: String {
        switch self {
        case .lesson: "Lesson"
        case .logiTest: "Typing test, Logi"
        case .splitTest: "Typing test, split keyboard"
        case .wristCheck: "Wrist check"
        case .compareShift: "Compare Shift positions"
        case .compareCommand: "Compare Command positions"
        }
    }

    /// Said while it counts down.
    public var howTo: String {
        switch self {
        case .lesson: "Rest both hands on the home row of the split keyboard."
        case .logiTest: "Hands on the Logi. Read each sentence, type it, press Enter."
        case .splitTest: "Hands on the split keyboard. Read each sentence, type it, press Enter."
        case .wristCheck: "Rest your forearms on the desk, palms down, under the camera."
        case .compareShift, .compareCommand: "Rest both hands on the home row. Every try starts with a tap on F."
        }
    }
}

/// The one thing to do next, and why.
public struct NextStep: Codable, Equatable, Sendable {
    /// nil when the next step is to rest or stop.
    public var activity: Activity?
    public var title: String
    public var reason: String

    public init(activity: Activity?, title: String, reason: String) {
        self.activity = activity
        self.title = title
        self.reason = reason
    }
}

/// Picks the next step from what has been done: the old keyboard's test before practice, on three days for a baseline
/// and then weekly; short lessons with rests between; and an end to the day. The numbers are judgement, not research:
/// lessons still got faster in their sixth minute, and four of them was a full first day.
public enum DayPlan {
    public static let lessonsADay = 4
    public static let restMinutes = 10.0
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
        // Tests come before practice, so tired or warmed-up hands do not change them.
        if lessons == 0 {
            if day.sinceLogi != 0, day.logiDays < baselineDays || (day.sinceLogi ?? retestDays) >= retestDays {
                return NextStep(activity: .logiTest, title: Activity.logiTest.title, reason: "About 3 minutes, before you practice.")
            }
            if day.lettersTaught, (day.sinceSplit ?? retestDays) >= retestDays {
                return NextStep(activity: .splitTest, title: Activity.splitTest.title, reason: "Once a week, to compare with the Logi.")
            }
        }
        if lessons >= lessonsADay {
            return NextStep(activity: nil, title: "Done for today", reason: "\(lessons) lessons is plenty. It settles in overnight.")
        }
        if let last = day.lessonEndsMs.max(), day.nowMs - last < restMinutes * 60000 {
            let left = Int((restMinutes - (day.nowMs - last) / 60000).rounded(.up))
            return NextStep(activity: nil, title: "Rest your hands", reason: "Next lesson in \(left) minute\(left == 1 ? "" : "s").")
        }
        return NextStep(activity: .lesson, title: day.level.map { "\($0) lesson" } ?? "Lesson",
                        reason: "About 6 minutes. Lesson \(lessons + 1) of up to \(lessonsADay) today.")
    }
}
