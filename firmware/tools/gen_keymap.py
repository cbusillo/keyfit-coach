# Writes the keymaps block of firmware/thumbfit/keymaps/thumbfit/keymap.c and firmware/matrix.json from the
# matrix measured on Dec 4 2026, and firmware/leds.json, each key's LED. Usage: uv run firmware/tools/gen_keymap.py
import json
from dataclasses import dataclass
from pathlib import Path

FIRMWARE = Path(__file__).resolve().parents[1]
KEYMAP_C = FIRMWARE / "thumbfit/keymaps/thumbfit/keymap.c"
MATRIX_JSON = FIRMWARE / "matrix.json"
LEDS_JSON = FIRMWARE / "leds.json"
MATRIX_ROWS, MATRIX_COLS = 14, 7
THUMB_ANGLES = [10, 310, 260, 210, 160, 110]
NO_KEY, SAME_AS_BELOW = "XXXX", "____"
SIX_BLANKS: list[str | None] = [None] * 6


@dataclass(frozen=True)
class HalfWiring:
    finger_rows: list[int]
    finger_cols: list[int]
    thumbs: list[tuple[int, int]]


WIRING = {
    "right": HalfWiring(finger_rows=[12, 11, 10, 9], finger_cols=[1, 2, 3, 4, 5, 6], thumbs=[(13, col) for col in range(6)]),
    "left": HalfWiring(
        # Moved to free places on Dec 26 2026: the 10 degree key (Space) from (5, 6), the 310 degree key (Tab) from (6, 4).
        finger_rows=[5, 4, 3, 2],
        finger_cols=[5, 4, 3, 2, 1, 0],
        thumbs=[(4, 6)] + [(6, col) for col in [5, 3, 2, 1, 0]],
    ),
}

Grid = list[list[str]]


def blank_grid(fill: str) -> Grid:
    return [[fill] * MATRIX_COLS for _ in range(MATRIX_ROWS)]


def place(grid: Grid, side: str, finger_rows: list[list[str | None]], thumbs: list[str | None]) -> None:
    wiring = WIRING[side]
    for matrix_row, keys in zip(wiring.finger_rows, finger_rows, strict=True):
        for matrix_col, key in zip(wiring.finger_cols, keys, strict=True):
            if key:
                grid[matrix_row][matrix_col] = key
    for (matrix_row, matrix_col), key in zip(wiring.thumbs, thumbs, strict=True):
        if key:
            grid[matrix_row][matrix_col] = key


def base_layer() -> Grid:
    grid = blank_grid(NO_KEY)
    place(
        grid,
        "right",
        [
            ["KC_6", "KC_7", "KC_8", "KC_9", "KC_0", "KC_MINS"],
            ["KC_Y", "KC_U", "KC_I", "KC_O", "KC_P", "KC_QUOT"],
            ["KC_H", "KC_J", "KC_K", "KC_L", "KC_SCLN", "KC_ENT"],
            ["KC_N", "KC_M", "KC_COMM", "KC_DOT", "KC_SLSH", "KC_RSFT"],
        ],
        ["LT(_SYM, KC_BSPC)", "KC_ENT", "KC_LCTL", "MO(_SYM)", "KC_RALT", "KC_DEL"],
    )
    place(
        grid,
        "left",
        [
            ["KC_5", "KC_4", "KC_3", "KC_2", "KC_1", "KC_ESC"],
            ["KC_T", "KC_R", "KC_E", "KC_W", "KC_Q", "KC_TAB"],
            ["KC_G", "KC_F", "KC_D", "KC_S", "KC_A", "KC_LGUI"],
            ["KC_B", "KC_V", "KC_C", "KC_X", "KC_Z", "KC_LSFT"],
        ],
        ["LT(_NAV, KC_SPC)", "KC_TAB", "KC_LSFT", "MO(_NAV)", "KC_LGUI", "KC_ESC"],
    )
    return grid


def nav_layer() -> Grid:
    grid = blank_grid(SAME_AS_BELOW)
    place(
        grid,
        "right",
        [
            SIX_BLANKS,
            ["KC_HOME", "KC_PGDN", "KC_PGUP", "KC_END", None, None],
            ["KC_LEFT", "KC_DOWN", "KC_UP", "KC_RGHT", None, None],
            SIX_BLANKS,
        ],
        SIX_BLANKS,
    )
    place(
        grid,
        "left",
        [
            SIX_BLANKS,
            SIX_BLANKS,
            [None, "KC_LSFT", "KC_LGUI", "KC_LALT", "KC_LCTL", None],
            ["QK_BOOT", None, None, None, None, None],
        ],
        SIX_BLANKS,
    )
    return grid


def sym_layer() -> Grid:
    grid = blank_grid(SAME_AS_BELOW)
    place(
        grid,
        "left",
        [
            [None, None, None, None, None, "KC_GRV"],
            ["KC_PLUS", "KC_RCBR", "KC_LCBR", "KC_AT", "KC_EXLM", None],
            ["KC_EQL", "KC_RPRN", "KC_LPRN", "KC_DLR", "KC_HASH", None],
            ["KC_PIPE", "KC_RBRC", "KC_LBRC", "KC_CIRC", "KC_PERC", None],
        ],
        SIX_BLANKS,
    )
    place(
        grid,
        "right",
        [
            ["KC_F6", "KC_F7", "KC_F8", "KC_F9", "KC_F10", "QK_BOOT"],
            ["KC_AMPR", "KC_ASTR", "KC_UNDS", "KC_BSLS", "KC_F12", None],
            SIX_BLANKS,
            SIX_BLANKS,
        ],
        SIX_BLANKS,
    )
    return grid


def mouse_layer() -> Grid:
    grid = blank_grid(SAME_AS_BELOW)
    place(
        grid,
        "right",
        [
            SIX_BLANKS,
            [None, "SPD_DN", "SPD_UP", None, None, None],
            ["SNIPE", "MS_BTN1", "MS_BTN2", "MS_BTN3", "DRAG_SCROLL", None],
            SIX_BLANKS,
        ],
        # Backspace right after a click has to be Backspace: J clicks.
        SIX_BLANKS,
    )
    return grid


def layer_block(name: str, grid: Grid, note: str) -> str:
    rows = ",\n".join("    {" + ", ".join(f"{key:<8}" for key in row) + "}" for row in grid)
    return f"  [{name}] = {{ // {note}\n{rows}\n  }},\n"


def keymaps_block() -> str:
    return (
        "// Raw matrix [row][col], 14 x 7, measured Dec 4 2026 (firmware/tools/gen_keymap.py writes this block).\n"
        "const uint16_t PROGMEM keymaps[][MATRIX_ROWS][MATRIX_COLS] = {\n"
        + layer_block(
            "_BASE",
            base_layer(),
            "outer columns: Shift bottom, Enter right home, Cmd Tab Esc left; 10 deg thumbs: Space (hold Nav), Backspace (hold Sym)",
        )
        + layer_block(
            "_NAV",
            nav_layer(),
            "hold left thumb 210 deg or Space: arrows on HJKL, page keys on YUIO; B = flashing mode (left)",
        )
        + layer_block(
            "_SYM",
            sym_layer(),
            "hold right thumb 210 deg or Backspace: symbols left, ` on the left outer number key, F-keys; - = flashing mode (right)",
        )
        + layer_block(
            "_MOUSE",
            mouse_layer(),
            "on by itself while the ball moves: J K L click, ; scrolls, H precision, U slower, I faster; thumb keys as below",
        )
        + "};\n\n"
    )


def write_keymap() -> None:
    source = KEYMAP_C.read_text()
    start, end = source.index("// Raw matrix"), source.index("// --- trackballs")
    KEYMAP_C.write_text(source[:start] + keymaps_block() + source[end:])


def write_matrix() -> None:
    matrix = {
        side: {
            "fingerRows": wiring.finger_rows,
            "fingerCols": wiring.finger_cols,
            "thumbs": [
                {"angle": angle, "row": row, "col": col} for angle, (row, col) in zip(THUMB_ANGLES, wiring.thumbs, strict=True)
            ],
        }
        for side, wiring in WIRING.items()
    }
    MATRIX_JSON.write_text(json.dumps(matrix, indent=1) + "\n")


def led_of(row: int, col: int) -> int:
    """v1's boards wire each LED in the order of its switch: down the six rows of each column, then along the last row.

    The camera found all 60 keys' LEDs there on Dec 6 2026. Another board design needs its own rule.
    """
    half, row_in_half = divmod(row, 7)
    return half * 49 + (6 * col + row_in_half if row_in_half < 6 else 42 + col)


def write_leds() -> None:
    keys = [
        key for wiring in WIRING.values() for key in [(r, c) for r in wiring.finger_rows for c in wiring.finger_cols] + wiring.thumbs
    ]
    LEDS_JSON.write_text(json.dumps({f"{row},{col}": led_of(row, col) for row, col in keys}, indent=2, sort_keys=True) + "\n")


if __name__ == "__main__":
    write_keymap()
    write_leds()
    write_matrix()
