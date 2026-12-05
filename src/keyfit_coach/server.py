from __future__ import annotations

import argparse
import json
import os
import subprocess
import threading
import webbrowser
from datetime import UTC, datetime
from http import HTTPStatus
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import TypeGuard

from .report import build_report, format_report, read_trials

REPO_ROOT = Path(__file__).resolve().parents[2]
SERVED_DIRECTORIES = ("web", "layout", "firmware")
DEFAULT_PORT = 8765
DEFAULT_DATA_DIR = Path.home() / "Library/Application Support/keyfit-coach"
MAX_BODY_BYTES = 64 * 1024


def data_dir() -> Path:
    return Path(os.environ.get("KEYFIT_COACH_DATA", DEFAULT_DATA_DIR))


def trials_path() -> Path:
    return data_dir() / "trials.jsonl"


def approved_layout_path() -> Path:
    return data_dir() / "approved-layout.json"


def proposal_path() -> Path:
    return data_dir() / "proposal.json"


def read_json(path: Path) -> dict | None:
    return json.loads(path.read_text()) if path.exists() else None


def save_approved_layout(layout: dict) -> None:
    path = approved_layout_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(layout, indent=1) + "\n")
    with (data_dir() / "layout-history.jsonl").open("a") as history:
        history.write(json.dumps({"saved_at": datetime.now(UTC).isoformat(), **layout}, separators=(",", ":")) + "\n")


def mark_proposal_applied() -> bool:
    path = proposal_path()
    if not path.exists():
        return False
    applied = data_dir() / "proposals" / f"applied-{datetime.now(UTC).strftime('%Y%m%dT%H%M%SZ')}.json"
    applied.parent.mkdir(parents=True, exist_ok=True)
    path.rename(applied)
    return True


def append_trial(trial: dict) -> None:
    path = trials_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("a") as trials_file:
        trials_file.write(json.dumps(trial, separators=(",", ":")) + "\n")


def is_valid_trial(trial: object) -> TypeGuard[dict]:
    return isinstance(trial, dict) and trial.get("kind") in {"thumb", "lesson", "posture"} and isinstance(trial.get("session"), str)


def is_valid_layout(layout: object) -> TypeGuard[dict]:
    if not isinstance(layout, dict) or not isinstance(layout.get("layers"), list) or not layout["layers"]:
        return False
    return all(is_valid_layer(layer) for layer in layout["layers"])


def is_valid_layer(layer: object) -> bool:
    if not isinstance(layer, dict) or not isinstance(layer.get("name"), str) or not isinstance(layer.get("grid"), list):
        return False
    return all(isinstance(row, list) and all(isinstance(code, str) for code in row) for row in layer["grid"])


class TutorHandler(SimpleHTTPRequestHandler):
    def __init__(self, *args: object, **kwargs: object) -> None:
        super().__init__(*args, directory=str(REPO_ROOT), **kwargs)

    # noinspection PyPep8Naming
    def do_GET(self) -> None:
        if self.path == "/":
            self.send_response(HTTPStatus.FOUND)
            self.send_header("Location", "/web/")
            self.end_headers()
            return
        if self.path == "/api/report":
            self.send_json(build_report(read_trials(trials_path())).to_json())
            return
        if self.path == "/api/layout":
            self.send_json({"layout": read_json(approved_layout_path())})
            return
        if self.path == "/api/proposal":
            self.send_json({"proposal": read_json(proposal_path())})
            return
        if not self.is_served_path():
            self.send_error(HTTPStatus.NOT_FOUND)
            return
        super().do_GET()

    # noinspection PyPep8Naming
    def do_POST(self) -> None:
        if self.path == "/api/proposal/applied":
            self.send_json({"applied": mark_proposal_applied()})
            return
        if self.path not in {"/api/trials", "/api/layout"}:
            self.send_error(HTTPStatus.NOT_FOUND)
            return
        length = int(self.headers.get("Content-Length", 0))
        if length > MAX_BODY_BYTES:
            self.send_error(HTTPStatus.REQUEST_ENTITY_TOO_LARGE)
            return
        try:
            body = json.loads(self.rfile.read(length))
        except json.JSONDecodeError:
            body = None
        if self.path == "/api/trials" and is_valid_trial(body):
            append_trial(body)
        elif self.path == "/api/layout" and is_valid_layout(body):
            save_approved_layout(body)
        else:
            self.send_error(HTTPStatus.BAD_REQUEST)
            return
        self.send_json({"saved": True})

    def end_headers(self) -> None:
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def is_served_path(self) -> bool:
        requested = Path(self.translate_path(self.path)).resolve()
        return any(requested.is_relative_to(REPO_ROOT / directory) for directory in SERVED_DIRECTORIES)

    def send_json(self, payload: dict) -> None:
        body = json.dumps(payload).encode()
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def serve(port: int, open_browser: bool) -> None:
    server = ThreadingHTTPServer(("127.0.0.1", port), TutorHandler)
    url = f"http://localhost:{port}/web/"
    print(f"KeyFit coach at {url} (data in {data_dir()}); Ctrl-C stops it.")
    if open_browser:
        threading.Timer(0.5, open_in_chrome, args=[url]).start()
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        server.server_close()


def open_in_chrome(url: str) -> None:
    opened = subprocess.run(["open", "-a", "Google Chrome", url], capture_output=True)
    if opened.returncode:
        webbrowser.open(url)


def main() -> None:
    parser = argparse.ArgumentParser(prog="keyfit-coach", description="KeyFit coach for the Thumb Fit split keyboard.")
    parser.add_argument("command", nargs="?", choices=["serve", "report"], default="serve")
    parser.add_argument("--port", type=int, default=DEFAULT_PORT)
    parser.add_argument("--no-browser", action="store_true", help="do not open Chrome")
    args = parser.parse_args()
    if args.command == "report":
        print(format_report(build_report(read_trials(trials_path()))))
        return
    serve(args.port, not args.no_browser)
