import Foundation

/// The split keyboard's own way out while practice mode keeps its keys and balls from the Mac: Esc, held alone. A tap of Esc is an
/// answer in the lessons that teach it, so Esc is passed on only once it is known to be one: when it comes up, or another key goes down.
public struct HoldToStop: Sendable {
    public static let holdMs = 2000.0

    public struct Event: Equatable, Sendable {
        public var key: String
        public var pressed: Bool
        public var at: Double
        public init(key: String, pressed: Bool, at: Double) {
            self.key = key
            self.pressed = pressed
            self.at = at
        }
    }

    /// The press being waited on: set only while Esc is down alone.
    public private(set) var waiting: Event?
    private var down: Set<String> = []

    public init() {}

    /// What to pass on now, in the order it was pressed.
    public mutating func key(_ event: Event, isWayOut: Bool) -> [Event] {
        let alone = down.isEmpty
        if event.pressed { down.insert(event.key) } else { down.remove(event.key) }
        if event.pressed, isWayOut, alone {
            waiting = event
            return []
        }
        guard let first = waiting else { return [event] }
        waiting = nil
        return [first, event]
    }

    /// When the hold's time is up: true when that same press is still down alone. It is then no answer, and is dropped.
    public mutating func ends(_ press: Event) -> Bool {
        guard waiting == press else { return false }
        waiting = nil
        return true
    }

    /// The keyboard went away, or the drill ended: nothing is held any more.
    public mutating func forget() { self = HoldToStop() }
}
