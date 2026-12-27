#!/usr/bin/env python3
"""Plays a person in the headset, in the Vision Pro simulator, so a run that needs one can be gone through without one.

    pretend.py open APP HANDS          starts KeyFit Vision with its check; HANDS holds recorded looks at two flat hands
    pretend.py left|right desk|block|away|down     puts a hand flat on the desk, on its side of the block, lifts it, or drops it out of sight
    pretend.py left|right restless     a hand that will not keep still
    pretend.py block 30-left|30-right|away         puts the block down with the 30 on that side, or takes it away; both hands lift for it
    pretend.py fingers DEGREES         turns both hands in by so much
    pretend.py pinch WORD              looks at the button with that word and pinches
    pretend.py look DEGREES            looks that far down: 0 is level, 18 the panel and the hands, 45 the desk
    pretend.py headset off|on
    pretend.py left|right misread      a hand lying right and read wrongly
    pretend.py other|back              another app comes to the front, and KeyFit is opened again
    pretend.py wait SECONDS            does nothing for a while
Time passes only while a command runs. Each prints what was heard meanwhile and where the picture of what is seen was saved.
"""

import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import time

DEVICE = os.environ["KEYFIT_PRETEND_DEVICE"]
OUT = pathlib.Path(os.environ["KEYFIT_PRETEND_OUT"])
APP = "com.shinycomputers.keyfit.vision"


def simctl(*words: str) -> str:
    return subprocess.run(["xcrun", "simctl", *words], check=True, capture_output=True, text=True).stdout.strip()


def documents() -> pathlib.Path:
    return pathlib.Path(simctl("get_app_container", DEVICE, APP, "data")) / "Documents"


def let_pass(folder: pathlib.Path, room: dict, seconds: float) -> None:
    """Runs the room for a while, then stops its clock and shows what is seen and heard."""
    counter = OUT / "count"
    number = int(counter.read_text()) + 1 if counter.exists() else 1
    counter.write_text(str(number))
    said = folder / "said.txt"
    before = len(said.read_text().splitlines()) if said.exists() and number > 1 else 0
    for paused, pause in ((False, seconds), (True, 0.5)):
        room["paused"] = paused
        partial = folder / "room.part"
        partial.write_text(json.dumps(room))
        partial.replace(folder / "room.json")
        time.sleep(pause)
    (OUT / "room.json").write_text(json.dumps(room))
    lines = said.read_text().splitlines()[before:] if said.exists() else []
    print("\n".join("Heard: " + line.split("\t", 1)[1] for line in lines) or "Heard nothing.")
    picture = OUT / f"seen-{number:03}.png"
    # The simulator's service may not write to every folder; this process may.
    with tempfile.TemporaryDirectory(dir="/tmp") as scratch:
        taken = pathlib.Path(scratch) / "seen.png"
        simctl("io", DEVICE, "screenshot", str(taken))
        subprocess.run(["sips", "-Z", "1600", str(taken)], check=True, capture_output=True)
        shutil.copyfile(taken, picture)
    print(f"Seen: {picture}")


def main() -> None:
    what, *rest = sys.argv[1:]
    OUT.mkdir(parents=True, exist_ok=True)
    kept = OUT / "room.json"
    room = json.loads(kept.read_text()) if kept.exists() else {"hands": {"left": "air", "right": "air"}, "pinches": 0}
    seconds = 2.0
    match what, rest:
        case "open", [app, hands]:
            simctl("install", DEVICE, app)
            folder = documents()
            for old in ("room.json", "said.txt"):
                (folder / old).unlink(missing_ok=True)
            (folder / "hands.json").write_bytes(pathlib.Path(hands).read_bytes())
            simctl("launch", "--terminate-running-process", DEVICE, APP, "-slopecheck")
            room, seconds = {"hands": {"left": "air", "right": "air"}, "pinches": 0}, 8.0
            (OUT / "count").unlink(missing_ok=True)
        case ("left" | "right") as side, [place]:
            room["hands"][side] = {"desk": "desk", "block": "block", "away": "air", "down": "lap", "restless": "restless", "misread": "misread"}[place]
        case "block", [("30-left" | "30-right" | "away") as side]:
            room["thirty"] = None if side == "away" else side[3:]
            room["hands"] = {"left": "air", "right": "air"}
        case "fingers", [degrees]:
            room["turnedIn"] = float(degrees)
        case "pinch", [word]:
            # The hand that pinches leaves where it lay.
            room["hands"]["right"] = "air"
            room["pinch"], room["pinches"] = word, room["pinches"] + 1
        case "look", [degrees]:
            room["down"], seconds = float(degrees), 0.3
        case "back", []:
            simctl("launch", DEVICE, APP)
            seconds = 4.0
        case "other", []:
            simctl("launch", DEVICE, "com.apple.mobilesafari")
            seconds = 4.0
        case "headset", [("off" | "on") as state]:
            room["off"] = state == "off"
        case "wait", [length]:
            seconds = min(30.0, float(length))
        case _:
            sys.exit(__doc__)
    let_pass(documents(), room, seconds)


if __name__ == "__main__":
    main()
