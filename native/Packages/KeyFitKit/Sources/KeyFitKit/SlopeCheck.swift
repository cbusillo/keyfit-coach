import Foundation

/// Checks how well the headset tells how far each palm is tipped, against a sheet leaned at an angle a gauge has read (cbusillo/keyfit-coach#43).
/// Four holds: both palms flat, the right on the sheet, the left on it, both flat again. The gauge's number goes in before the palm goes on. After that
/// it goes on by itself: a hold begins once the hands asked for lie still where they belong, and is taken again if they move.
public struct SlopeCheck: Sendable {
    public enum Step: Int, CaseIterable, Codable, Sendable {
        case flat, right, left, flatAgain

        /// The hand on the sheet; nil while both lie on the desk.
        public var onSheet: HandSides.Side? { self == .right ? .right : self == .left ? .left : nil }
        public var hands: [HandSides.Side] { onSheet.map { [$0] } ?? HandSides.Side.allCases }

        /// Said and shown while the hands are to be laid down.
        var words: String {
            switch self {
            case .flat: "Both palms flat on the desk, fingers straight ahead."
            case .right: "Take the gauge off. Right palm flat on the sheet, fingers straight ahead."
            case .left: "Take the gauge off. Left palm flat on the sheet, fingers straight ahead."
            case .flatAgain: "Move the sheet away. Both palms flat on the desk again."
            }
        }

        /// Said and shown while the sheet is set up.
        var setup: String? {
            switch self {
            case .flat, .flatAgain: nil
            case .right: "Lean the sheet on the book, high side on your left. Put the gauge on it and enter what it shows."
            case .left: "Turn the sheet round, high side on your right. Enter what the gauge shows now."
            }
        }
    }

    /// Any slope in here will do.
    public static let slopes = 25.0 ... 50.0

    /// The number being entered. The last one stays until the first digit takes its place.
    public struct Entry: Equatable, Sendable {
        public private(set) var text: String
        /// From before, and not yet said to be right.
        public private(set) var kept: Bool

        init(_ last: Double?) {
            text = last.map { $0.formatted(.number.precision(.fractionLength(0 ... 1)).locale(Locale(identifier: "en_US_POSIX"))) } ?? ""
            kept = true
        }

        public static let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "⌫"]

        mutating func press(_ key: String) {
            if key == "⌫" {
                text = kept ? "" : String(text.dropLast())
                kept = false
                return
            }
            if kept { (text, kept) = ("", false) }
            let next = text + key
            // Two digits, and one after the point.
            guard next.wholeMatch(of: /[0-9]{1,2}(\.[0-9]?)?/) != nil else { return }
            text = next
        }

        public var degrees: Double? { Double(text).flatMap { SlopeCheck.slopes.contains($0) ? $0 : nil } }
        /// Whole enough to be judged, and no slope that will do.
        public var isOut: Bool { degrees == nil && text.count >= 2 }
    }

    /// One look at one hand: how it lies in the room.
    public struct Look: Codable, Equatable, Sendable {
        public var ms: Double
        /// Toward the fingers, across the knuckles to the index finger, and out of the palm or its back: three directions fixed to the hand.
        var hand: [[Double]]
        /// Level, to the side the little finger is on.
        var outward: [Double]
        var wrist: [Double]
        /// How far the line across the knuckles is tipped, the index finger's side up. Only for the first hold: it does not run straight across the
        /// hand, so on a steep slope it reads short.
        var knuckles: Double

        /// `points` are the hand's 21 world points, y up.
        public init?(ms: Double, points: [[Double]]) {
            guard points.count == 21, points.allSatisfy({ $0.count == 3 }) else { return nil }
            let across = zip(points[5], points[17]).map(-), along = zip(points[9], points[0]).map(-)
            guard let line = Self.unit(across, atLeast: 0.02), let ahead = Self.unit(along, atLeast: 0.02), let level = Self.unit([-along[2], 0, along[0]], atLeast: 0.01),
                  let side = Self.unit(zip(across, ahead).map { $0 - $1 * Self.dot(across, ahead) }, atLeast: 0.02) else { return nil }
            self.ms = ms
            hand = [ahead, side, [ahead[1] * side[2] - ahead[2] * side[1], ahead[2] * side[0] - ahead[0] * side[2], ahead[0] * side[1] - ahead[1] * side[0]]]
            outward = Self.dot(level, across) < 0 ? level : level.map { -$0 }
            wrist = points[0]
            knuckles = asin(min(1, max(-1, line[1]))) * 180 / .pi
        }

        /// Straight up, as the hand has it.
        var up: [Double] { hand.map { $0[1] } }

        /// How far the hand is tipped from where it lay flat, the index finger's side up. `flat` is what was up for the hand then.
        func tip(from flat: [Double]) -> Double {
            let now = (0 ..< 3).map { axis in (0 ..< 3).reduce(0.0) { $0 + hand[$1][axis] * flat[$1] } }
            return atan2(Self.dot(now, outward), now[1]) * 180 / .pi
        }

        static func dot(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).map(*).reduce(0, +) }

        static func unit(_ a: [Double], atLeast: Double) -> [Double]? {
            let length = dot(a, a).squareRoot()
            return length > atLeast ? a.map { $0 / length } : nil
        }
    }

    public struct Hold: Codable, Equatable, Sendable {
        public var step: Step
        public var side: HandSides.Side
        /// What the gauge read; 0 on the desk.
        public var known: Double
        /// How far the palm is tipped from the first flat hold, as read.
        public var slope: Double
        /// Nine in ten looks lie within this of it.
        public var spread: Double
        public var looks: Int
        public var fromMs: Double
        public var toMs: Double
        /// The person said it was right although it did not look so.
        public var saidSo: Bool
    }

    public enum Event: Equatable, Sendable { case say(String), done }
    public enum Phase: Equatable, Sendable { case setting, waiting, holding(share: Double), done }

    public private(set) var step = Step.flat
    public private(set) var phase = Phase.waiting
    public private(set) var hint = ""
    /// What the picture's hands show at once, so nobody wonders whether they are noticed.
    public enum Sight: Equatable, Sendable { case unseen, seen, right }
    public private(set) var sights: [HandSides.Side: Sight] = [:]
    public private(set) var entry = Entry(nil)
    /// The slope the sheet has now.
    public private(set) var angle: Double?
    /// What to do, as shown.
    public var words: String { phase == .setting ? step.setup ?? step.words : step.words }
    /// Offered once the hands have lain still a while without looking right.
    public private(set) var offersNext = false
    public private(set) var holds: [Hold] = []
    /// What was up for each hand in the first flat hold.
    private var flat: [HandSides.Side: [Double]] = [:]
    private var looks: [HandSides.Side: [Look]] = [:]
    private var stepFrom: Double?
    private var holdFrom: Double?
    private var hintFrom: (words: String, ms: Double)?
    private var saidHint = ""
    private var stillFrom: Double?
    private var saidSo = false

    static let holdMs = 3000.0, stillMs = 1000.0, leastMs = 1500.0, lostMs = 400.0
    /// The line across a flat hand's knuckles slopes some 8 degrees on the hands seen so far. Only for telling whether the first hold is near flat; never for the result.
    static let usualFlat = 8.0
    /// How far from its slope a palm may read and still be taken to lie there: enough to tell the sheet from the desk, and far more than the result allows.
    static let near = 15.0
    /// On the sheet, further off than this, the number is asked about first: typed wrong it would look like the headset's mistake. What the result
    /// allows is less, so a reading that is off still fails.
    static let asksAbove = 8.0
    static let nextAfterMs = 10_000.0

    public init() {}

    public mutating func add(_ side: HandSides.Side, _ look: Look) {
        looks[side, default: []].append(look)
        looks[side]?.removeAll { $0.ms < look.ms - Self.holdMs - 1500 }
    }

    public mutating func press(_ key: String) { if phase == .setting { entry.press(key) } }

    /// Done was pinched: the sheet stands, and this is its slope.
    public mutating func enter(ms: Double) -> [Event] {
        guard phase == .setting, let degrees = entry.degrees else { return [] }
        (angle, phase, stepFrom) = (degrees, .waiting, ms)
        return [.say(step.words)]
    }

    /// The number was wrong, or the sheet has been moved since.
    public mutating func change(ms: Double) -> [Event] {
        guard phase == .waiting, step.setup != nil else { return [] }
        return askAgain("Enter what the gauge shows.", ms: ms)
    }

    private mutating func askAgain(_ words: String, ms: Double) -> [Event] {
        (phase, stepFrom, stillFrom, hint, hintFrom, saidHint, offersNext, saidSo) = (.setting, ms, nil, "", nil, "", false, false)
        entry = Entry(angle)
        return [.say(words)]
    }

    /// Next was pinched: the hands lie as asked, whatever it looks like from here. On the sheet the other hand pinches.
    public mutating func next(ms: Double) -> [Event] {
        guard phase == .waiting, offersNext else { return [] }
        (saidSo, offersNext, stillFrom, hint, hintFrom) = (true, false, nil, "", nil)
        stepFrom = ms
        return [.say(step.onSheet.map { "Leave your \($0.rawValue) hand there." } ?? "Hands back on the desk, and hold still.")]
    }

    /// The words again, such as after the headset was off.
    public mutating func again(ms: Double) -> [Event] {
        guard phase != .done else { return [] }
        if phase != .setting { phase = .waiting }
        (holdFrom, stepFrom, stillFrom, hint, hintFrom) = (nil, ms, nil, "", nil)
        return [.say(words)]
    }

    private func fits(_ side: HandSides.Side, _ slope: Double) -> Bool { abs(slope - known(side)) < (step.onSheet == nil ? Self.near : Self.asksAbove) }

    private func known(_ side: HandSides.Side) -> Double { step.onSheet == side ? angle ?? 0 : 0 }

    /// Called many times a second. Hints wait while something is being said; a hold does not, and whoever speaks breaks off for it.
    public mutating func tick(ms: Double, speaking: Bool = false) -> [Event] {
        guard phase != .done else { return [] }
        guard let since = stepFrom else {
            stepFrom = ms
            return [.say(step.words)]
        }
        guard phase != .setting else { return [] }
        for side in step.hands {
            // Only once it lies still: a hand on its way there passes through the right slope too.
            let now = still(side, ms: ms) && looks[side]?.last.map { fits(side, slope(side, $0)) } ?? false
            sights[side] = !sees(side, ms: ms) ? .unseen : now || holdFrom != nil ? .right : .seen
        }
        if let from = holdFrom { return hold(from: from, ms: ms) }
        // The other hand lies on the sheet, so tipped the other way by as much. Said at once: the words have been taken wrongly.
        if let hand = step.onSheet, sights[hand] != .right, let other = HandSides.Side.allCases.first(where: { $0 != hand }), still(other, ms: ms),
           let last = looks[other]?.last, abs(slope(other, last) + (angle ?? 0)) < Self.asksAbove {
            stillFrom = nil
            return wait("That is your \(other.rawValue) hand. Use your \(hand.rawValue).", after: 500, ms: ms, speaking: false)
        }
        let unseen = step.hands.filter { !sees($0, ms: ms) }
        guard unseen.isEmpty else {
            stillFrom = nil
            return wait(unseen.count == 2 ? "Can't see your hands." : "Can't see your \(unseen[0].rawValue) hand.", after: 5000, ms: ms, speaking: speaking)
        }
        guard step.hands.allSatisfy({ still($0, ms: ms) }) else {
            stillFrom = nil
            return ms - since > 12_000 ? wait(step.onSheet.map { "Hold your \($0.rawValue) hand still." } ?? "Hold both hands still.", after: 6000, ms: ms, speaking: speaking) : clear()
        }
        stillFrom = stillFrom ?? ms
        if !saidSo, let wrong = wrong(ms: ms) {
            // The sheet has to be turned, and then it lies at another slope.
            if wrong == .otherSide {
                let events = wait(wrong.words, after: 1000, ms: ms, speaking: false)
                return events.isEmpty ? [] : askAgain("The high side goes on your \(step == .right ? "left" : "right"). Turn it round and enter what the gauge shows then.", ms: ms)
            }
            offersNext = offersNext || ms - (stillFrom ?? ms) > Self.nextAfterMs
            return wait(wrong.words, after: 1000, ms: ms, speaking: speaking && !wrong.isNumber)
        }
        guard ms - since >= Self.leastMs else { return [] }
        (holdFrom, phase, hint, hintFrom, offersNext) = (ms, .holding(share: 0), "", nil, false)
        return [.say("Hold still.")]
    }

    private mutating func hold(from: Double, ms: Double) -> [Event] {
        let kept = step.hands.map { side in (side, (looks[side] ?? []).filter { $0.ms >= from - 200 }) }
        for (side, looks) in kept where !sees(side, ms: ms) || !steady(side, looks, slope: 6, wrist: 0.025) {
            (holdFrom, phase, stillFrom) = (nil, .waiting, nil)
            hint = sees(side, ms: ms) ? "Once more. Hold still." : "Can't see your \(side.rawValue) hand."
            (saidHint, hintFrom) = (hint, (hint, ms))
            return [.say(hint)]
        }
        guard ms - from >= Self.holdMs else {
            phase = .holding(share: (ms - from) / Self.holdMs)
            return []
        }
        for (side, looks) in kept {
            if flat[side] == nil {
                flat[side] = Look.unit((0 ..< 3).map { axis in looks.reduce(0.0) { $0 + $1.up[axis] } }, atLeast: 0.01)
            }
            let slopes = looks.map { slope(side, $0) }.sorted(), middle = slopes[slopes.count / 2]
            let off = slopes.map { abs($0 - middle) }.sorted()
            holds.append(Hold(step: step, side: side, known: known(side), slope: middle, spread: off[off.count * 9 / 10], looks: slopes.count, fromMs: from, toMs: ms, saidSo: saidSo))
        }
        (holdFrom, stillFrom, saidSo, saidHint, hint) = (nil, nil, false, "", "")
        guard let following = Step(rawValue: step.rawValue + 1) else {
            phase = .done
            return [.say("Good. That's all, thank you."), .done]
        }
        (step, phase, stepFrom, sights) = (following, following.setup == nil ? .waiting : .setting, ms, [:])
        entry = Entry(angle)
        return [.say("Good. " + words)]
    }

    /// Shows a hint once it has been so for a while, and says it once.
    private mutating func wait(_ words: String, after: Double, ms: Double, speaking: Bool) -> [Event] {
        if hintFrom?.words != words { hintFrom = (words, ms) }
        // Another hint stays until this one is due, so the line does not flicker.
        guard let from = hintFrom, ms - from.ms >= after, !speaking else { return [] }
        hint = words
        guard saidHint != words else { return [] }
        saidHint = words
        return [.say(words)]
    }

    private mutating func clear() -> [Event] {
        (hint, hintFrom) = ("", nil)
        return []
    }

    private func sees(_ side: HandSides.Side, ms: Double) -> Bool { looks[side]?.last.map { ms - $0.ms < Self.lostMs } ?? false }

    private func still(_ side: HandSides.Side, ms: Double) -> Bool {
        let recent = (looks[side] ?? []).filter { $0.ms > ms - Self.stillMs }
        return (recent.first.map { ms - $0.ms > Self.stillMs * 0.8 } ?? false) && steady(side, recent, slope: 4, wrist: 0.015)
    }

    /// One look in ten may be off either way.
    private func steady(_ side: HandSides.Side, _ looks: [Look], slope: Double, wrist: Double) -> Bool {
        guard looks.count >= 5 else { return false }
        func range(_ values: [Double]) -> Double {
            let sorted = values.sorted()
            return sorted[sorted.count * 9 / 10] - sorted[sorted.count / 10]
        }
        return range(looks.map { self.slope(side, $0) }) < slope && (0 ..< 3).allSatisfy { axis in range(looks.map { $0.wrist[axis] }) < wrist }
    }

    private struct Wrong: Equatable {
        var words: String
        /// The palm lies on the sheet, so nothing more has to be heard first.
        var isNumber = false
        static let otherSide = Wrong(words: "The high side goes on the other side.")
    }

    /// What looks wrong about hands that lie still, if anything.
    private func wrong(ms: Double) -> Wrong? {
        for side in step.hands {
            let recent = (looks[side] ?? []).filter { $0.ms > ms - Self.stillMs }.map { slope(side, $0) }.sorted(), now = recent[recent.count / 2]
            if fits(side, now) { continue }
            guard let hand = step.onSheet else { return .init(words: "Lay both palms flat on the desk.") }
            // Tipped the other way, or not at all, or by another slope than was entered.
            return now < -Self.near ? .otherSide : now < Self.near ? .init(words: "Lay your \(hand.rawValue) palm on the sheet.") : .init(words: "Does the gauge show \(entry.text)°? If not, pinch Change.", isNumber: true)
        }
        return nil
    }

    private func slope(_ side: HandSides.Side, _ look: Look) -> Double { flat[side].map(look.tip) ?? look.knuckles - Self.usualFlat }

    // MARK: The result

    public struct Row: Codable, Equatable, Sendable {
        public var step: Step
        public var known: Double
        public var read: Double
        public var spread: Double
    }

    public struct Result: Codable, Equatable, Sendable {
        public var side: HandSides.Side
        public var rows: [Row]
        public var passed: Bool
    }

    /// Each arm by itself, by the rule written before the run: the slope within 5 degrees, flat again within 3, and nine in ten looks of
    /// every hold within 3 of its middle. An arm with a hold missing has not passed.
    public static func results(_ holds: [Hold]) -> [Result] {
        HandSides.Side.allCases.compactMap { side in
            let own = holds.filter { $0.side == side }
            guard !own.isEmpty else { return nil }
            let rows = own.map { Row(step: $0.step, known: $0.known, read: $0.slope, spread: $0.spread) }
            let passed = Set(rows.map(\.step)) == Set(Step.allCases.filter { $0.hands.contains(side) }) && rows.allSatisfy { abs($0.read - $0.known) <= ($0.step.onSheet == nil ? 3 : 5) && $0.spread <= 3 }
            return Result(side: side, rows: rows, passed: passed)
        }
    }
}
