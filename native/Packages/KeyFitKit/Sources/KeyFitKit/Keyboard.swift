import Foundation

/// One line from the Thumb Fit's console. The formats are listed in the keymap
/// (`firmware/thumbfit/keymaps/thumbfit/keymap.c`); every timed line ends with the board's clock in milliseconds.
public enum KeyboardLine: Equatable, Sendable {
    case key(row: Int, col: Int, pressed: Bool, boardMs: Double)
    case layer(highest: Int, mask: UInt32, boardMs: Double)
    /// A ball moved; the console's "L" or "R" is parsed into the half it belongs to.
    case move(side: HandSides.Side, x: Int, y: Int, boardMs: Double)
    case scroll(vertical: Int, horizontal: Int, boardMs: Double)
    case speed(percent: Int)
    case tick(boardMs: Double)
    /// The keyboard's practice mode turning on or off (keys stop or start reaching the computer).
    case practice(on: Bool, boardMs: Double)

    public init?(_ line: String) {
        let parts = line.split(separator: " ").map(String.init)
        func int(_ index: Int) -> Int? { parts.indices.contains(index) ? Int(parts[index]) : nil }
        func ms(_ index: Int) -> Double? { parts.indices.contains(index) ? Double(parts[index]) : nil }
        switch (parts.first, parts.count) {
        case ("KEY", 5):
            guard let row = int(1), let col = int(2), let pressed = int(3), let at = ms(4) else { return nil }
            self = .key(row: row, col: col, pressed: pressed == 1, boardMs: at)
        case ("LAYER", 4):
            guard let highest = int(1), let mask = UInt32(parts[2]), let at = ms(3) else { return nil }
            self = .layer(highest: highest, mask: mask, boardMs: at)
        case ("MOVE", 5):
            guard let side = ["L": HandSides.Side.left, "R": .right][parts[1]], let x = int(2), let y = int(3), let at = ms(4)
            else { return nil }
            self = .move(side: side, x: x, y: y, boardMs: at)
        case ("SCROLL", 4):
            guard let vertical = int(1), let horizontal = int(2), let at = ms(3) else { return nil }
            self = .scroll(vertical: vertical, horizontal: horizontal, boardMs: at)
        case ("SPEED", 2):
            guard parts[1].hasSuffix("%"), let percent = Int(parts[1].dropLast()) else { return nil }
            self = .speed(percent: percent)
        case ("PRACTICE", 3):
            guard let mode = int(1), let at = ms(2) else { return nil }
            self = .practice(on: mode == 1, boardMs: at)
        case ("TICK", 2):
            guard let at = ms(1) else { return nil }
            self = .tick(boardMs: at)
        default:
            return nil
        }
    }

    public var kind: String {
        switch self {
        case .key: "key"
        case .layer: "layer"
        case .move: "move"
        case .scroll: "scroll"
        case .speed: "speed"
        case .tick: "tick"
        case .practice: "practice"
        }
    }

    public var boardMs: Double? {
        switch self {
        case let .key(_, _, _, at), let .layer(_, _, at), let .move(_, _, _, at), let .scroll(_, _, at), let .tick(at),
             let .practice(_, at): at
        case .speed: nil
        }
    }
}

/// Maps the board's clock to the Mac's. A console line can reach the Mac late but never early, so over a sliding
/// window the line that arrived soonest after its board time gives the offset. How far typical lines arrive after
/// that soonest one is the error bound: the offset is right to within the usual delay.
public struct BoardClock: Sendable {
    public struct Estimate: Equatable, Sendable {
        /// Mac time minus board time, in milliseconds: add it to a board time to get the Mac time.
        public var offsetMs: Double
        public var errorMs: Double
    }

    private struct Sample {
        var macMs: Double
        var gapMs: Double
    }

    private var samples: [Sample] = []
    private var lastBoardMs: Double?
    private let windowMs: Double
    /// Fewer lines than this give a soonest arrival that is not yet typical: just after the keyboard was plugged
    /// in, three lines gave a 4.9 ms bound where five or more gave under 2 ms.
    public static let fewestSamples = 5

    public init(windowMs: Double = 60_000) {
        self.windowMs = windowMs
    }

    /// Every timed line is a sample, with the Mac time it arrived.
    public mutating func add(boardMs: Double, macMs: Double) {
        // The board's clock starts again from zero when it restarts or is plugged back in.
        if let lastBoardMs, boardMs < lastBoardMs - 1000 { samples.removeAll() }
        lastBoardMs = boardMs
        samples.append(Sample(macMs: macMs, gapMs: macMs - boardMs))
        samples.removeAll { $0.macMs < macMs - windowMs }
    }

    public mutating func reset() {
        samples.removeAll()
        lastBoardMs = nil
    }

    public var estimate: Estimate? {
        guard samples.count >= Self.fewestSamples, let soonest = samples.map(\.gapMs).min() else { return nil }
        let delays = samples.map { $0.gapMs - soonest }.sorted()
        return Estimate(offsetMs: soonest, errorMs: delays[delays.count / 2])
    }

    public func macMs(fromBoard boardMs: Double) -> Double? {
        estimate.map { boardMs + $0.offsetMs }
    }
}
