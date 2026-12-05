from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import threading
import webbrowser
from dataclasses import dataclass
from datetime import UTC, datetime
from http import HTTPStatus
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import TypeGuard
from urllib.parse import parse_qs, urlparse

from .live import LiveState
from .relay import RemoteRelay, server_time_ms
from .reload import RELOAD_ENV
from .reload import run as run_with_reload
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
    return (
        isinstance(trial, dict)
        and trial.get("kind") in {"thumb", "lesson", "posture", "tapHold"}
        and isinstance(trial.get("session"), str)
    )


def is_valid_layout(layout: object) -> TypeGuard[dict]:
    if not isinstance(layout, dict) or not isinstance(layout.get("layers"), list) or not layout["layers"]:
        return False
    return all(is_valid_layer(layer) for layer in layout["layers"])


def is_valid_layer(layer: object) -> bool:
    if not isinstance(layer, dict) or not isinstance(layer.get("name"), str) or not isinstance(layer.get("grid"), list):
        return False
    return all(isinstance(row, list) and all(isinstance(code, str) for code in row) for row in layer["grid"])


RELAY = RemoteRelay()
LIVE = LiveState(REPO_ROOT)
REMOTE_PAGE_FILES = ("web/remote.html", "web/app.css", "web/js/")
REMOTE_UPLOAD = "/api/remote/frames"


@dataclass(frozen=True)
class IpadAccess:
    public_url: str
    listen_host: str
    listen_port: int
    allowed_clients: frozenset[str]


class IpadServer(ThreadingHTTPServer):
    def __init__(self, access: IpadAccess) -> None:
        super().__init__((access.listen_host, access.listen_port), RemoteHandler)
        self.allowed_clients = access.allowed_clients

    def verify_request(self, request: object, client_address: tuple[str, int]) -> bool:
        return not self.allowed_clients or client_address[0] in self.allowed_clients


class RemoteListener:
    def __init__(self) -> None:
        self.server: IpadServer | None = None
        self.access: IpadAccess | None = None

    def start(self, code: str) -> str | None:
        if self.access is None:
            raise RemoteSetupError("Start the coach with --ipad-url and --ipad-listen to let the iPad connect.")
        if self.server is None:
            server = IpadServer(self.access)
            threading.Thread(target=server.serve_forever, daemon=True).start()
            self.server = server
        return self.url(code)

    def url(self, code: str | None) -> str | None:
        if self.access is None or code is None:
            return None
        return f"{self.access.public_url.rstrip('/')}/web/remote.html?code={code}"

    def stop(self) -> None:
        if self.server is not None:
            self.server.shutdown()
            self.server.server_close()
            self.server = None


class RemoteSetupError(Exception):
    pass


LISTENER = RemoteListener()


class CoachHandler(SimpleHTTPRequestHandler):
    def __init__(self, *args: object, **kwargs: object) -> None:
        super().__init__(*args, directory=str(REPO_ROOT), **kwargs)

    def read_json_body(self) -> object:
        length = int(self.headers.get("Content-Length", 0))
        if length > MAX_BODY_BYTES:
            return None
        try:
            return json.loads(self.rfile.read(length))
        except json.JSONDecodeError:
            return None

    def end_headers(self) -> None:
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def send_json(self, payload: dict) -> None:
        body = json.dumps(payload).encode()
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def accept_upload(self) -> None:
        body = self.read_json_body()
        wanted = RELAY.accept(body) if isinstance(body, dict) else None
        if wanted is None:
            self.send_error(HTTPStatus.FORBIDDEN)
            return
        self.send_json(
            {
                "saved": True,
                "wanted": wanted,
                "version": LIVE.page_version() if LIVE.reload_enabled else None,
                "testing": LIVE.page_is_testing(),
            }
        )


class RemoteHandler(CoachHandler):
    # noinspection PyPep8Naming
    def do_GET(self) -> None:
        if self.path == "/api/time":
            self.send_json({"ms": server_time_ms()})
            return
        requested = urlparse(self.path).path.lstrip("/")
        if not any(requested == allowed or requested.startswith(allowed) for allowed in REMOTE_PAGE_FILES):
            self.send_error(HTTPStatus.NOT_FOUND)
            return
        super().do_GET()

    # noinspection PyPep8Naming
    def do_POST(self) -> None:
        if self.path != REMOTE_UPLOAD:
            self.send_error(HTTPStatus.NOT_FOUND)
            return
        self.accept_upload()


class TutorHandler(CoachHandler):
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
        if self.path == "/api/time":
            self.send_json({"ms": server_time_ms()})
            return
        if self.path == "/api/version":
            self.send_json(
                {
                    "reload": LIVE.reload_enabled,
                    "boot": LIVE.boot_id,
                    "version": LIVE.page_version() if LIVE.reload_enabled else None,
                    "restartPending": LIVE.restart_pending,
                }
            )
            return
        if self.path == "/api/status":
            self.send_json({"busy": LIVE.page_is_testing()})
            return
        if self.path == "/api/remote/device":
            self.send_json(RELAY.snapshot())
            return
        if self.path == "/api/remote/session":
            self.send_json({"active": RELAY.code is not None, "code": RELAY.code, "url": LISTENER.url(RELAY.code)})
            return
        if self.path.startswith("/api/remote/frames"):
            since = float(parse_qs(urlparse(self.path).query).get("since", ["0"])[0])
            self.send_json({"frames": RELAY.frames_since(since)})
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
        if self.path == "/api/remote/start":
            self.start_remote_session()
            return
        if self.path == "/api/remote/stop":
            LISTENER.stop()
            RELAY.stop()
            remote_session_path().unlink(missing_ok=True)
            self.send_json({"stopped": True})
            return
        if self.path == REMOTE_UPLOAD:
            self.accept_upload()
            return
        if self.path == "/api/remote/control":
            body = self.read_json_body()
            if isinstance(body, dict):
                RELAY.want(camera=body.get("camera"), running=body.get("running"), watching=body.get("watching"))
            self.send_json({"saved": True})
            return
        if self.path == "/api/page-state":
            body = self.read_json_body()
            state = body if isinstance(body, dict) else {}
            if isinstance(state.get("page"), str):
                LIVE.report_page_state(state["page"], testing=state.get("testing") is True)
            self.send_json({"saved": True})
            return
        if self.path == "/api/restart-pending":
            LIVE.restart_pending = True
            self.send_json({"saved": True})
            return
        if self.path not in {"/api/trials", "/api/layout"}:
            self.send_error(HTTPStatus.NOT_FOUND)
            return
        body = self.read_json_body()
        if self.path == "/api/trials" and is_valid_trial(body):
            append_trial(body)
        elif self.path == "/api/layout" and is_valid_layout(body):
            save_approved_layout(body)
        else:
            self.send_error(HTTPStatus.BAD_REQUEST)
            return
        self.send_json({"saved": True})

    def start_remote_session(self) -> None:
        code = RELAY.start()
        save_remote_session(code)
        try:
            url = LISTENER.start(code)
        except RemoteSetupError as error:
            self.send_json({"code": code, "url": None, "problem": str(error)})
            return
        self.send_json({"code": code, "url": url, "problem": None})

    def is_served_path(self) -> bool:
        requested = Path(self.translate_path(self.path)).resolve()
        return any(requested.is_relative_to(REPO_ROOT / directory) for directory in SERVED_DIRECTORIES)


def remote_session_path() -> Path:
    return data_dir() / "ipad-session.json"


def save_remote_session(code: str) -> None:
    path = remote_session_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps({"code": code}) + "\n")


def resume_remote_session() -> None:
    saved = read_json(remote_session_path())
    if not saved or LISTENER.access is None:
        return
    RELAY.resume(saved["code"])
    LISTENER.start(saved["code"])
    print("Resumed the iPad session; the iPad reconnects by itself.", flush=True)


def serve(port: int, open_browser: bool) -> None:
    server = ThreadingHTTPServer(("127.0.0.1", port), TutorHandler)
    resume_remote_session()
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


def ipad_access(url: str | None, listen: str | None, allowed: list[str]) -> IpadAccess | None:
    if url is None and listen is None:
        return None
    if url is None or listen is None or ":" not in listen:
        raise ValueError("--ipad-url and --ipad-listen HOST:PORT go together")
    host, port = listen.rsplit(":", 1)
    return IpadAccess(public_url=url, listen_host=host, listen_port=int(port), allowed_clients=frozenset(allowed))


def main() -> None:
    parser = argparse.ArgumentParser(prog="keyfit-coach", description="KeyFit coach for the Thumb Fit split keyboard.")
    parser.add_argument("command", nargs="?", choices=["serve", "report"], default="serve")
    parser.add_argument("--port", type=int, default=DEFAULT_PORT)
    parser.add_argument("--no-browser", action="store_true", help="do not open Chrome")
    parser.add_argument("--reload", action="store_true", help="restart on code changes and reload open pages, never mid-session")
    parser.add_argument(
        "--ipad-url", help="address the iPad opens, e.g. https://keyfit.example.com (a proxy in front of --ipad-listen)"
    )
    parser.add_argument(
        "--ipad-listen", help="HOST:PORT on this Mac the proxy reaches, e.g. 192.168.1.50:8766; open only during a session"
    )
    parser.add_argument("--ipad-allow", action="append", default=[], help="only this client address may connect (repeatable)")
    args = parser.parse_args()
    if args.command == "report":
        print(format_report(build_report(read_trials(trials_path()))))
        return
    try:
        LISTENER.access = ipad_access(args.ipad_url, args.ipad_listen, args.ipad_allow)
    except ValueError as error:
        parser.error(str(error))
    if args.reload:
        run_with_reload([argument for argument in sys.argv[1:] if argument != "--reload"], args.port, REPO_ROOT)
        return
    LIVE.reload_enabled = os.environ.get(RELOAD_ENV) == "1"
    serve(args.port, not args.no_browser)
