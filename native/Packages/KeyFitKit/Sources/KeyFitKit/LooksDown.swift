/// How often someone tipped their head down to the keys, from a camera at their side. In a lesson with pictures (December 27) every one of nine such
/// moments was a look at the keyboard, and 32 other pictures all showed eyes on the screen. A glance with the eyes alone is not seen.
public struct LooksDown: Sendable {
    /// Below how the head is held for the screen. Those pictures had nothing between 5 and 9.
    static let tipped = 6.5, back = 3.5
    /// One look alone may be a point gone astray. Fewer than these in all say nothing of a whole lesson.
    static let atLeast = 2, enough = 100

    private var degrees: [Double] = []

    public init() {}

    public mutating func add(_ headDown: Double) { degrees.append(headDown) }

    /// nil when too little was seen.
    public var times: Int? {
        guard degrees.count >= Self.enough else { return nil }
        // For the screen, the higher part of the time: someone who looks down for half a lesson still looks up in between.
        let screen = degrees.sorted()[degrees.count / 4]
        var times = 0, run = 0
        for one in degrees {
            if one > screen + Self.tipped {
                run += 1
                if run == Self.atLeast { times += 1 }
            } else if one < screen + Self.back || run < Self.atLeast { run = 0 }
        }
        return times
    }
}
