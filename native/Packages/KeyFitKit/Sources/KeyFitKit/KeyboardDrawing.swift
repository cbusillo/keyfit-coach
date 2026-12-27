import Foundation

/// One half's key outlines as Cosmos exports them (`layout/keys-left.json`, `keys-right.json`): millimetres seen from
/// above, y toward the number row.
public struct KeyOutlines: Decodable, Sendable {
    public struct Key: Decodable, Sendable {
        public var cluster: String
        public var designRow: Int?
        public var ball: Bool
        public var center: [Double]
        public var corners: [[Double]]
    }

    public var side: HandSides.Side
    public var keys: [Key]
}

/// Both halves laid out to draw, each key tied to its matrix position. Ported from the web coach's layout.js.
public struct KeyboardDrawing: Codable, Equatable, Sendable {
    public struct DrawnKey: Codable, Equatable, Sendable, Identifiable {
        public var id: String { "\(row),\(col)" }
        public var side: HandSides.Side
        public var row: Int
        public var col: Int
        /// Millimetres, the two balls 96 mm apart; y toward the number row.
        public var center: [Double]
        /// Height of the key's top above the desk in millimetres, from the layout; 0 if the export has none.
        public var height: Double = 0
        public var points: [[Double]]
        /// The thumb key's direction around the ball, nil for finger keys.
        public var angle: Int?
    }

    public struct DrawnBall: Codable, Equatable, Sendable {
        public var side: HandSides.Side
        public var center: [Double]
        public var radius: Double
    }

    public var keys: [DrawnKey]
    public var balls: [DrawnBall]

    /// Where each ball is drawn, and its size; finger keys more than this apart sideways are in different columns.
    static let ballX = 48.0, ballRadius = 17.0, columnGapMm = 8.0

    public struct Mismatch: Error, CustomStringConvertible {
        public var description: String
    }

    public init(halves: [KeyOutlines], wiring: KeyboardWiring) throws {
        var keys: [DrawnKey] = []
        var balls: [DrawnBall] = []
        for half in halves {
            let wired = half.side == .left ? wiring.left : wiring.right
            guard let ball = half.keys.first(where: \.ball) else { throw Mismatch(description: "\(half.side) half has no ball") }
            let shift = (half.side == .left ? -Self.ballX : Self.ballX) - ball.center[0]
            func place(_ point: [Double]) -> [Double] { [point[0] + shift, point[1]] }
            balls.append(DrawnBall(side: half.side, center: place(ball.center), radius: Self.ballRadius))
            func inward(_ key: KeyOutlines.Key) -> Double {
                half.side == .left ? ball.center[0] - key.center[0] : key.center[0] - ball.center[0]
            }
            let fingers = half.keys.filter { $0.cluster == "fingers" }.sorted { inward($0) < inward($1) }
            var column = 0
            for (index, key) in fingers.enumerated() {
                if index > 0, inward(key) - inward(fingers[index - 1]) > Self.columnGapMm { column += 1 }
                guard let designRow = key.designRow, wired.fingerRows.indices.contains(designRow - 1),
                      wired.fingerCols.indices.contains(column)
                else { throw Mismatch(description: "a \(half.side) finger key has no matrix position") }
                keys.append(DrawnKey(
                    side: half.side, row: wired.fingerRows[designRow - 1], col: wired.fingerCols[column],
                    center: place(key.center), height: key.center.count > 2 ? key.center[2] : 0,
                    points: key.corners.map(place), angle: nil
                ))
            }
            for key in half.keys where key.cluster == "thumbs" && !key.ball {
                let dx = key.center[0] - ball.center[0], dy = key.center[1] - ball.center[1]
                let drawn = atan2(dy, dx) * 180 / .pi
                let angle = Self.normalized(half.side == .right ? drawn : 180 - drawn)
                guard let thumb = wired.thumbs.min(by: { Self.apart($0.angle, angle) < Self.apart($1.angle, angle) }) else {
                    throw Mismatch(description: "\(half.side) half has no thumb wiring")
                }
                keys.append(DrawnKey(
                    side: half.side, row: thumb.row, col: thumb.col, center: place(key.center),
                    height: key.center.count > 2 ? key.center[2] : 0, points: key.corners.map(place), angle: thumb.angle
                ))
            }
        }
        guard Set(keys.map(\.id)).count == keys.count else {
            throw Mismatch(description: "two drawn keys map to the same matrix position; check firmware/matrix.json against the layout")
        }
        self.keys = keys
        self.balls = balls
    }

    private static func normalized(_ degrees: Double) -> Double {
        (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    }

    private static func apart(_ a: Int, _ b: Double) -> Double {
        let difference = abs(Double(a) - b).truncatingRemainder(dividingBy: 360)
        return min(difference, 360 - difference)
    }
}

extension KeycodeTable {
    /// A short label for a key on screen; empty for a key that does nothing or falls through.
    public func label(_ code: UInt16) -> String {
        if code <= 1 { return "" }
        if code & 0xFFE0 == Self.momentary || code & 0xF000 == Self.layerTap {
            // "KC_SPC on tap, NAV on hold" becomes "Space / Nav"; "hold NAV" becomes "Nav".
            let named = name(code)
            if named.hasPrefix("hold ") { return Self.word(String(named.dropFirst(5))) }
            let parts = named.components(separatedBy: " on tap, ")
            if parts.count == 2 { return "\(Self.short(parts[0])) / \(Self.word(parts[1].replacingOccurrences(of: " on hold", with: "")))" }
        }
        return Self.short(name(code))
    }

    private static func word(_ layer: String) -> String { layer.prefix(1).uppercased() + layer.dropFirst().lowercased() }

    static let shortNames: [String: String] = [
        "LGUI": "Cmd", "RGUI": "Cmd", "LCMD": "Cmd", "RCMD": "Cmd", "LCTL": "Ctrl", "RCTL": "Ctrl", "LALT": "Opt", "RALT": "Opt", "ALGR": "Opt",
        "LOPT": "Opt", "ROPT": "Opt", "LSFT": "Shift", "RSFT": "Shift", "ENT": "Enter", "BSPC": "Bksp", "SPC": "Space",
        "ESC": "Esc", "TAB": "Tab", "DEL": "Del", "GRV": "`", "MINS": "-", "EQL": "=", "LBRC": "[", "RBRC": "]", "BSLS": "\\",
        "SCLN": ";", "QUOT": "'", "COMM": ",", "DOT": ".", "SLSH": "/", "LEFT": "←", "RGHT": "→", "UP": "↑", "DOWN": "↓",
        "PGUP": "PgUp", "PGDN": "PgDn", "HOME": "Home", "END": "End", "EXLM": "!", "AT": "@", "HASH": "#", "DLR": "$",
        "PERC": "%", "CIRC": "^", "AMPR": "&", "ASTR": "*", "LPRN": "(", "RPRN": ")", "LCBR": "{", "RCBR": "}", "PIPE": "|",
        "PLUS": "+", "UNDS": "_", "QK_BOOT": "Boot", "MS_BTN1": "Click", "MS_BTN2": "Right", "MS_BTN3": "Middle",
    ]

    static func short(_ name: String) -> String {
        let bare = name.hasPrefix("KC_") ? String(name.dropFirst(3)) : name
        return shortNames[bare] ?? shortNames[name] ?? bare
    }
}
