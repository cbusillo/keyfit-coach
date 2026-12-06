@testable import KeyFitKit
import Foundation
import Testing

private let keycodes: [String: UInt16] = [
    "KC_NO": 0, "KC_TRNS": 1, "KC_A": 0x04, "KC_SPC": 0x2C, "KC_BSPC": 0x2A, "KC_LGUI": 0xE3, "KC_DOWN": 0x51,
    "QK_KB_0": 0x7E00,
]

private let source = """
enum layers { _BASE, _NAV };
enum custom_keycodes { DRAG_SCROLL = QK_KB_0, SNIPE };
#define ____ KC_TRNS
#define XXXX KC_NO
const uint16_t PROGMEM keymaps[][MATRIX_ROWS][MATRIX_COLS] = {
  [_BASE] = { // a note, with a comma and a } brace
    {KC_LGUI , LT(_NAV, KC_SPC), MO(_NAV)},
    {XXXX    , SNIPE   , KC_A    }
  },
  [_NAV] = { // second
    {____    , ____    , DRAG_SCROLL},
    {____    , ____    , ____    }
  },
};
"""

/// Breaks when a keymap.c construct is read to the wrong value, which would make the Mac write the wrong key.
@Test func readsEveryKeymapConstructToItsValue() throws {
    let keymap = try Keymap(keymapC: source, keycodes: keycodes)
    #expect(keymap.layerNames == ["_BASE", "_NAV"])
    #expect(keymap.layers[0] == [[0xE3, 0x412C, 0x5221], [0, 0x7E01, 0x04]])
    #expect(keymap.layers[1] == [[1, 1, 0x7E00], [1, 1, 1]])
}

/// Breaks when a difference is missed, a matching key is listed, or a position is named wrongly.
@Test func listsOnlyDifferencesByPosition() throws {
    let keymap = try Keymap(keymapC: source, keycodes: keycodes)
    let names = KeycodeTable(keycodes: keycodes, keymapC: source)
    let wiring = KeyboardWiring(
        left: .init(fingerRows: [9, 9, 0, 9], fingerCols: [9, 9, 9, 9, 9, 0], thumbs: [.init(angle: 10, row: 0, col: 1)]),
        right: .init(fingerRows: [], fingerCols: [], thumbs: [])
    )
    var live = keymap.layers
    live[0][0][0] = 0x51 // Down where Cmd belongs
    live[0][0][1] = 0x2C // plain Space where Space-or-Nav belongs
    let differences = KeyDifference.between(live: live, files: keymap, names: names, wiring: wiring)
    #expect(differences.map(\.position) == ["Left half, outer column, home row", "Left thumb, 10° key"])
    #expect(differences.map(\.liveName) == ["KC_DOWN", "KC_SPC"])
    #expect(differences.map(\.wantedName) == ["KC_LGUI", "KC_SPC on tap, NAV on hold"])
}

/// Breaks when the real firmware keymap can no longer be read, which would leave the Mac nothing to compare against.
@Test func readsTheRepositoryKeymap() throws {
    let firmware = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../../../firmware").standardizedFileURL
    let keycodes = try JSONDecoder().decode([String: UInt16].self, from: Data(contentsOf: firmware.appendingPathComponent("keycodes.json")))
    let source = try String(contentsOf: firmware.appendingPathComponent("thumbfit/keymaps/thumbfit/keymap.c"), encoding: .utf8)
    let keymap = try Keymap(keymapC: source, keycodes: keycodes)
    let wiring = try JSONDecoder().decode(KeyboardWiring.self, from: Data(contentsOf: firmware.appendingPathComponent("matrix.json")))
    #expect(!keymap.layers.isEmpty)
    // Every wired key exists in every layer.
    let wired = [wiring.left, wiring.right].flatMap { half in
        half.fingerRows.flatMap { row in half.fingerCols.map { (row, $0) } } + half.thumbs.map { ($0.row, $0.col) }
    }
    for layer in keymap.layers {
        #expect(wired.allSatisfy { layer.indices.contains($0.0) && layer[$0.0].indices.contains($0.1) })
    }
}
