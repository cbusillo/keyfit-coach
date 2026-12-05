# Writes firmware/keycodes.json (QMK keycode name -> 16-bit value) from a QMK tree's headers, so the coach can
# read and write the keymap stored on the board over VIA. Usage: uv run firmware/tools/gen_keycodes.py [qmk tree]
import json
import re
import sys
from pathlib import Path

FIRMWARE = Path(__file__).resolve().parents[1]
KEYCODES_JSON = FIRMWARE / "keycodes.json"
DEFAULT_QMK_TREE = Path("/Volumes/Developer-Artifacts/host-caches/qmk_firmware")
ENUM_ENTRY = re.compile(r"^\s+(\w+)\s*=\s*(0x[0-9A-Fa-f]+|\w+),", re.MULTILINE)
SIMPLE_DEFINE = re.compile(r"^#define\s+(\w+)\s+(0x[0-9A-Fa-f]+|\w+|S\(\w+\)|LSFT\(\w+\))\s*(?://.*)?$", re.MULTILINE)
SHIFTED = re.compile(r"^(?:S|LSFT)\((\w+)\)$")
SHIFT_BIT = 0x0200
MAX_KEYCODE = 0xFFFF


def read_definitions(qmk_tree: Path) -> dict[str, str]:
    definitions: dict[str, str] = {}
    for name, value in ENUM_ENTRY.findall((qmk_tree / "quantum/keycodes.h").read_text()):
        definitions[name] = value
    for header in ("quantum/quantum_keycodes.h", "quantum/keymap_extras/keymap_us.h"):
        for name, value in SIMPLE_DEFINE.findall((qmk_tree / header).read_text()):
            definitions.setdefault(name, value)
    return definitions


def resolve(name: str, definitions: dict[str, str], seen: frozenset[str] = frozenset()) -> int | None:
    value = definitions.get(name)
    if value is None or name in seen:
        return None
    if value.startswith("0x"):
        return int(value, 16)
    shifted = SHIFTED.match(value)
    if shifted:
        base = resolve(shifted.group(1), definitions, seen | {name})
        return None if base is None else SHIFT_BIT | base
    return resolve(value, definitions, seen | {name})


def keycode_table(qmk_tree: Path) -> dict[str, int]:
    definitions = read_definitions(qmk_tree)
    table: dict[str, int] = {}
    for name in sorted(definitions):
        value = resolve(name, definitions)
        if value is not None and value <= MAX_KEYCODE:
            table[name] = value
    return table


if __name__ == "__main__":
    tree = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_QMK_TREE
    KEYCODES_JSON.write_text(json.dumps(keycode_table(tree), indent=0, separators=(",", ":")) + "\n")
