# /// script
# dependencies = ["hidapi"]
# ///
# Print and optionally save the Thumb Fit console (the line formats are listed in the keymap).
# Usage: uv run firmware/tools/console.py [seconds] [logfile]
import sys
import time
from pathlib import Path

import hid

VENDOR_ID, PRODUCT_ID, CONSOLE_USAGE_PAGE = 0xCB00, 0x0001, 0xFF31
REPORT_SIZE = 64
IDLE_SLEEP_SECONDS = 0.005


def open_console() -> hid.device:
    found = next((info for info in hid.enumerate(VENDOR_ID, PRODUCT_ID) if info["usage_page"] == CONSOLE_USAGE_PAGE), None)
    if found is None:
        raise SystemExit("Thumb Fit console not found (is the left half plugged in?)")
    console = hid.device()
    console.open_path(found["path"])
    console.set_nonblocking(True)
    return console


def read_lines(console: hid.device, seconds: float, log_path: Path | None) -> None:
    pending, deadline = "", time.time() + seconds
    with log_path.open("a") if log_path else open("/dev/null", "w") as log:
        while time.time() < deadline:
            report = console.read(REPORT_SIZE)
            if not report:
                time.sleep(IDLE_SLEEP_SECONDS)
                continue
            pending += bytes(report).split(b"\0")[0].decode(errors="replace")
            while "\n" in pending:
                line, pending = pending.split("\n", 1)
                stamped = f"{time.time():.3f} {line}"
                print(stamped, flush=True)
                log.write(stamped + "\n")


if __name__ == "__main__":
    read_lines(open_console(), float(sys.argv[1]) if len(sys.argv) > 1 else 30, Path(sys.argv[2]) if len(sys.argv) > 2 else None)
