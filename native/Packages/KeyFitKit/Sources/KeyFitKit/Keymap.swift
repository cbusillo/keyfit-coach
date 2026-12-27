import Foundation

/// The keyboard's layout as the firmware files define it: `keymap.c` (layers of 14 x 7 keycodes), named with
/// `firmware/keycodes.json` (QMK name to 16-bit value). The firmware files are the one layout; the keyboard is brought
/// in line with them.
public struct Keymap: Equatable, Sendable {
    public var layerNames: [String]
    /// `[layer][row][col]`.
    public var layers: [[[UInt16]]]

    public struct ParseError: Error, CustomStringConvertible {
        public var description: String
    }

    public init(layerNames: [String], layers: [[[UInt16]]]) {
        self.layerNames = layerNames
        self.layers = layers
    }

    public init(keymapC source: String, keycodes: [String: UInt16]) throws {
        let names = KeycodeTable(keycodes: keycodes, keymapC: source)
        guard let layerEnum = Self.firstMatch(#"enum\s+layers\s*\{([^}]*)\}"#, in: source) else {
            throw ParseError(description: "keymap.c has no `enum layers`")
        }
        layerNames = layerEnum.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard let blockStart = source.range(of: "keymaps[][MATRIX_ROWS][MATRIX_COLS] = {") else {
            throw ParseError(description: "keymap.c has no keymaps block")
        }
        var layers: [[[UInt16]]] = Array(repeating: [], count: layerNames.count)
        let block = source[blockStart.upperBound...]
        let layerPattern = try NSRegularExpression(pattern: #"\[(\w+)\]\s*=\s*\{"#)
        let text = String(block)
        for match in layerPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let nameRange = Range(match.range(at: 1), in: text), let index = layerNames.firstIndex(of: String(text[nameRange])),
                  let bodyStart = Range(match.range, in: text)?.upperBound
            else { continue }
            layers[index] = try Self.rows(in: text[bodyStart...], names: names, layerNames: layerNames)
        }
        guard layers.allSatisfy({ !$0.isEmpty }) else { throw ParseError(description: "a layer in `enum layers` has no keymap") }
        self.layers = layers
    }

    /// The rows of one layer: `{a, b, ...}` lists until the layer's closing brace. Commas inside `LT(...)` stay.
    private static func rows(in text: Substring, names: KeycodeTable, layerNames: [String]) throws -> [[UInt16]] {
        var rows: [[UInt16]] = []
        var depth = 0, parens = 0
        var token = ""
        var row: [UInt16] = []
        var inComment = false
        var previous: Character = " "
        for character in text {
            if inComment {
                if character == "\n" { inComment = false }
                continue
            }
            if character == "/", previous == "/" {
                inComment = true
                token = String(token.dropLast())
                continue
            }
            previous = character
            switch character {
            case "{":
                depth += 1
                token = ""
                row = []
            case "}":
                if depth == 0 { return rows }
                try row.append(names.code(token, layers: layerNames))
                rows.append(row)
                token = ""
                depth -= 1
            case "(":
                parens += 1
                token.append(character)
            case ")":
                parens -= 1
                token.append(character)
            case "," where parens == 0:
                if depth > 0 { try row.append(names.code(token, layers: layerNames)) }
                token = ""
            default:
                if depth > 0 { token.append(character) }
            }
        }
        throw ParseError(description: "a layer never closes")
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }
}

/// QMK keycode names both ways: from a name in `keymap.c` to its value, and from a value read off the keyboard to a
/// name a person can read.
public struct KeycodeTable: Sendable {
    private var values: [String: UInt16]
    private var names: [UInt16: String] = [:]
    private var layerNames: [String] = []

    static let momentary: UInt16 = 0x5220
    static let layerTap: UInt16 = 0x4000

    public init(keycodes: [String: UInt16], keymapC: String = "") {
        values = keycodes
        // The keymap's own names: `#define ____ KC_TRNS` and `enum custom_keycodes { DRAG_SCROLL = QK_KB_0, SNIPE, ... }`.
        let defines = (try? NSRegularExpression(pattern: #"#define\s+(\w+)\s+(\w+)\s*$"#, options: .anchorsMatchLines))?
            .matches(in: keymapC, range: NSRange(keymapC.startIndex..., in: keymapC)) ?? []
        for match in defines {
            guard let name = Range(match.range(at: 1), in: keymapC), let value = Range(match.range(at: 2), in: keymapC),
                  let code = keycodes[String(keymapC[value])]
            else { continue }
            values[String(keymapC[name])] = code
        }
        if let range = keymapC.range(of: #"enum\s+custom_keycodes\s*\{[^}]*\}"#, options: .regularExpression) {
            let body = keymapC[range].drop { $0 != "{" }.dropFirst().prefix { $0 != "}" }
            var next: UInt16?
            for entry in body.split(separator: ",") {
                let parts = entry.split(separator: "=").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                guard let name = parts.first, !name.isEmpty else { continue }
                if parts.count == 2 { next = keycodes[parts[1]] }
                guard let code = next else { continue }
                values[name] = code
                next = code + 1
            }
        }
        for (name, code) in values where names[code].map({ Self.better(name, than: $0) }) ?? true {
            names[code] = name
        }
        if let layers = keymapC.range(of: #"enum\s+layers\s*\{[^}]*\}"#, options: .regularExpression) {
            layerNames = keymapC[layers].drop { $0 != "{" }.dropFirst().prefix { $0 != "}" }
                .split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
    }

    /// Short `KC_` names read best; otherwise the shortest.
    private static func better(_ name: String, than other: String) -> Bool {
        let a = (name.hasPrefix("KC_") ? 0 : 1, name.count, name), b = (other.hasPrefix("KC_") ? 0 : 1, other.count, other)
        return a < b
    }

    func code(_ raw: String, layers: [String]) throws -> UInt16 {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = values[token] { return value }
        func inner(_ prefix: String) -> [String]? {
            guard token.hasPrefix(prefix + "("), token.hasSuffix(")") else { return nil }
            return token.dropFirst(prefix.count + 1).dropLast().split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        if let args = inner("MO"), args.count == 1, let layer = layers.firstIndex(of: args[0]) {
            return Self.momentary | UInt16(layer)
        }
        if let args = inner("LT"), args.count == 2, let layer = layers.firstIndex(of: args[0]), let tap = values[args[1]] {
            return Self.layerTap | UInt16(layer) << 8 | (tap & 0xFF)
        }
        throw Keymap.ParseError(description: "unknown keycode \(token)")
    }

    /// A readable name for a value from the keyboard.
    public func name(_ code: UInt16) -> String {
        if let name = names[code] { return name }
        func layer(_ index: UInt16) -> String {
            layerNames.indices.contains(Int(index)) ? layerNames[Int(index)].trimmingCharacters(in: ["_"]) : "layer \(index)"
        }
        if code & 0xFFE0 == Self.momentary { return "hold \(layer(code & 0x1F))" }
        if code & 0xF000 == Self.layerTap {
            let tap = names[code & 0xFF] ?? String(format: "0x%02X", code & 0xFF)
            return "\(tap) on tap, \(layer(code >> 8 & 0x0F)) on hold"
        }
        return String(format: "0x%04X", code)
    }
}

/// Where a matrix position sits on the keyboard, from `firmware/matrix.json`, in words.
public struct KeyboardWiring: Codable, Equatable, Sendable {
    public struct Half: Codable, Equatable, Sendable {
        public struct Thumb: Codable, Equatable, Sendable {
            public var angle: Int
            public var row: Int
            public var col: Int
        }

        /// Top to bottom: number row, top letter row, home row, bottom row.
        public var fingerRows: [Int]
        /// Inner to outer.
        public var fingerCols: [Int]
        public var thumbs: [Thumb]
    }

    public var left: Half
    public var right: Half

    static let rowNames = ["number row", "top letter row", "home row", "bottom row"]
    static let columnNames = ["inner column", "index column", "middle column", "ring column", "pinky column", "outer column"]

    /// Which half a key is on, or nil for a position no key is wired to.
    public func side(row: Int, col: Int) -> HandSides.Side? {
        for (side, half) in [(HandSides.Side.left, left), (.right, right)] {
            if half.thumbs.contains(where: { $0.row == row && $0.col == col })
                || (half.fingerRows.contains(row) && half.fingerCols.contains(col)) {
                return side
            }
        }
        return nil
    }

    /// The finger that presses a key in normal typing: by column for finger keys (the inner and index columns are
    /// the index finger, the pinky and outer columns the pinky), and the thumb for thumb keys.
    public func finger(row: Int, col: Int) -> Finger? {
        for half in [left, right] {
            if half.thumbs.contains(where: { $0.row == row && $0.col == col }) { return .thumb }
            if half.fingerRows.contains(row), let c = half.fingerCols.firstIndex(of: col) {
                return [Finger.index, .index, .middle, .ring, .pinky, .pinky][c]
            }
        }
        return nil
    }

    public func describe(row: Int, col: Int) -> String {
        for (side, half) in [("Left", left), ("Right", right)] {
            if let thumb = half.thumbs.first(where: { $0.row == row && $0.col == col }) {
                return "\(side) thumb, \(thumb.angle)° key"
            }
            if let r = half.fingerRows.firstIndex(of: row), let c = half.fingerCols.firstIndex(of: col) {
                return "\(side) half, \(Self.columnNames[c]), \(Self.rowNames[r])"
            }
        }
        return "matrix row \(row), column \(col)"
    }
}

/// One key where the keyboard differs from the firmware files.
public struct KeyDifference: Codable, Equatable, Sendable {
    public var layer: Int
    public var layerName: String
    public var row: Int
    public var col: Int
    public var position: String
    public var live: UInt16
    public var liveName: String
    public var wanted: UInt16
    public var wantedName: String

    /// Every key on every layer the files define where the keyboard holds something else.
    public static func between(live: [[[UInt16]]], files: Keymap, names: KeycodeTable, wiring: KeyboardWiring) -> [KeyDifference] {
        var differences: [KeyDifference] = []
        for (layer, rows) in files.layers.enumerated() where live.indices.contains(layer) {
            for (row, cols) in rows.enumerated() where live[layer].indices.contains(row) {
                for (col, wanted) in cols.enumerated() where live[layer][row].indices.contains(col) {
                    let have = live[layer][row][col]
                    guard have != wanted else { continue }
                    differences.append(KeyDifference(
                        layer: layer, layerName: files.layerNames[layer].trimmingCharacters(in: ["_"]), row: row, col: col,
                        position: wiring.describe(row: row, col: col), live: have, liveName: names.name(have),
                        wanted: wanted, wantedName: names.name(wanted)
                    ))
                }
            }
        }
        return differences
    }
}
