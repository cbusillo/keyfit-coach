from __future__ import annotations

import argparse
import json
import os
import subprocess
import threading
import webbrowser
from http import HTTPStatus
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from .report import build_report, format_report, read_trials

REPO_ROOT = Path(__file__).resolve().parents[2]
SERVED_DIRECTORIES = ("web", "layout", "firmware")
DEFAULT_PORT = 8765
DEFAULT_DATA_DIR = Path.home() / "Library/Application Support/keyfit-coach"
MAX_TRIAL_BYTES = 64 * 1024


def data_dir() -> Path:
    return Path(os.environ.get("KEYFIT_COACH_DATA", DEFAULT_DATA_DIR))


def trials_path() -> Path:
    return data_dir() / "trials.jsonl"


def append_trial(trial: dict) -> None:
    path = trials_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("a") as trials_file:
        trials_file.write(json.dumps(trial, separators=(",", ":")) + "\n")


def is_valid_trial(trial: object) -> bool:
    return isinstance(trial, dict) and trial.get("kind") in {"thumb", "lesson"} and isinstance(trial.get("session"), str)


class TutorHandler(SimpleHTTPRequestHandler):
    def __init__(self, *args: object, **kwargs: object) -> None:
        super().__init__(*args, directory=str(REPO_ROOT), **kwargs)

    def do_GET(self) -> None:
        if self.path == "/":
            self.send_response(HTTPStatus.FOUND)
            self.send_header("Location", "/web/")
            self.end_headers()
            return
        if self.path == "/api/report":
            self.send_json(build_report(read_trials(trials_path())).to_json())
            return
        if not self.is_served_path():
            self.send_error(HTTPStatus.NOT_FOUND)
            return
        super().do_GET()

    def do_POST(self) -> None:
        if self.path != "/api/trials":
            self.send_error(HTTPStatus.NOT_FOUND)
            return
        length = int(self.headers.get("Content-Length", 0))
        if length > MAX_TRIAL_BYTES:
            self.send_error(HTTPStatus.REQUEST_ENTITY_TOO_LARGE)
            return
        try:
            trial = json.loads(self.rfile.read(length))
        except json.JSONDecodeError:
            trial = None
        if not is_valid_trial(trial):
            self.send_error(HTTPStatus.BAD_REQUEST)
            return
        append_trial(trial)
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

    def log_message(self, format: str, *args: object) -> None:
        if not self.path.startswith("/api/report"):
            super().log_message(format, *args)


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
    opened = subprocess.run(["open", "-a", "Google Chrome", url], check=False, capture_output=True)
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
