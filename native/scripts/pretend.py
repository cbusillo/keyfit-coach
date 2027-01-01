#!/usr/bin/env python3
"""Plays a person in the headset, in the Vision Pro simulator, so a run that needs one can be gone through without one.

    open APP HANDS                  starts the check; HANDS holds recorded looks at two flat hands
    left|right desk|sheet           lays a hand flat on the desk, or on the leaned sheet
    left|right away|down            lifts a hand, or drops it out of sight
    left|right restless|misread     a hand that will not keep still, or lies right and is read wrongly
    sheet high-left|high-right|away sets up the sheet with the gauge on it; both hands lift for it
    sheet steeper|flatter           moves the book
    fingers DEGREES                 turns both hands in by so much
    pinch left|right WORD...        looks at each button with that word and pinches with that hand
    look DEGREES                    looks that far down: 0 is level, 18 the panel and the hands, 45 the desk
    headset off|on
    other|back                      another app comes to the front, and KeyFit is opened again
    wait SECONDS                    does nothing for a while

Time passes only while a command runs. Each prints what was heard meanwhile and where the picture of what is seen was saved.
KEYFIT_PRETEND_DEVICE names the simulator, KEYFIT_PRETEND_OUT the folder for the pictures.
"""

import json
import os
import pathlib
import random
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


def save_what_is_seen(picture: pathlib.Path) -> None:
    with tempfile.TemporaryDirectory(dir="/tmp") as folder_the_simulator_may_write:
        taken = pathlib.Path(folder_the_simulator_may_write) / "seen.png"
        simctl("io", DEVICE, "screenshot", str(taken))
        subprocess.run(["sips", "-Z", "1600", str(taken)], check=True, capture_output=True)
        shutil.copyfile(taken, picture)


def let_time_pass(folder: pathlib.Path, room: dict, seconds: float) -> None:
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
    save_what_is_seen(picture)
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
            room["hands"][side] = {
                "desk": "desk",
                "sheet": "sheet",
                "away": "air",
                "down": "lap",
                "restless": "restless",
                "misread": "misread",
            }[place]
        case "sheet", [("high-left" | "high-right") as side]:
            room["high"] = side.removeprefix("high-")
            room["angle"] = round(room.get("angle", random.uniform(29, 45)) + random.uniform(-1.4, 1.4), 1)
            room["hands"] = {"left": "air", "right": "air"}
        case "sheet", [("steeper" | "flatter") as change]:
            room["angle"] = round(room["angle"] + (9 if change == "steeper" else -9), 1)
            room["hands"] = {"left": "air", "right": "air"}
        case "sheet", ["away"]:
            room["high"] = None
            room["hands"] = {"left": "air", "right": "air"}
        case "fingers", [degrees]:
            room["turnedIn"] = float(degrees)
        case "pinch", [("left" | "right") as side, *words] if words:
            room["hands"][side] = "air"
            room["pinch"], room["pinches"] = words, room["pinches"] + 1
            seconds = 1.0 + len(words)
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
    let_time_pass(documents(), room, seconds)


if __name__ == "__main__":
    main()
