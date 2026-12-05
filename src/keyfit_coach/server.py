from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import threading
import webbrowser
from dataclasses import dataclass
from http import HTTPStatus
from http.cookies import SimpleCookie
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, quote, urlparse

from .live import LiveState
from .pairing import Pairing
from .relay import RemoteRelay, server_time_ms
from .reload import RELOAD_ENV
from .reload import run as run_with_reload
from .report import build_report, format_report, read_trials
from .store import (
    append_trial,
    approved_layout_path,
    is_valid_layout,
    is_valid_trial,
    mark_proposal_applied,
    paired_devices_path,
    proposal_path,
    read_json,
    save_approved_layout,
    trials_path,
)

REPO_ROOT = Path(__file__).resolve().parents[2]
SERVED_DIRECTORIES = ("web", "layout", "firmware")
DEFAULT_PORT = 8765
MAX_BODY_BYTES = 64 * 1024
TOKEN_COOKIE = "keyfit_token"
TOKEN_COOKIE_SECONDS = 400 * 24 * 3600
SHORT_PATHS = {"/": "/web/", "/ipad": "/web/remote.html", "/pair": "/web/pair.html"}
PAIRING_PAGE_FILES = {"/web/pair.html", "/web/app.css", "/web/js/pair.js"}
REMOTE_UPLOAD = "/api/remote/frames"

RELAY = RemoteRelay()
LIVE = LiveState(REPO_ROOT)


class Settings:
    pairing: Pairing | None = None
    lan_url: str | None = None


def pairing() -> Pairing:
    if Settings.pairing is not None:
        return Settings.pairing
    created = Pairing(paired_devices_path())
    Settings.pairing = created
    return created


@dataclass(frozen=True)
class LanAccess:
    public_url: str
    listen_host: str
    listen_port: int
    allowed_clients: frozenset[str]


class CoachHandler(SimpleHTTPRequestHandler):
    trusted_without_pairing = True

    def __init__(self, *args: object, **kwargs: object) -> None:
        super().__init__(*args, directory=str(REPO_ROOT), **kwargs)

    @property
    def route(self) -> str:
        return urlparse(self.path).path

    def is_trusted(self) -> bool:
        return self.trusted_without_pairing or pairing().is_paired(self.token())

    def token(self) -> str | None:
        cookie = SimpleCookie(self.headers.get("Cookie", ""))
        return cookie[TOKEN_COOKIE].value if TOKEN_COOKIE in cookie else None

    def is_pairing_route(self) -> bool:
        return self.route in PAIRING_PAGE_FILES or self.route == "/pair" or self.route == "/api/pair"

    def turn_away(self) -> None:
        if self.route.startswith("/api/"):
            self.send_json({"paired": False}, HTTPStatus.UNAUTHORIZED)
            return
        self.redirect(f"/pair?next={quote(self.path)}")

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

    def send_json(self, payload: dict, status: HTTPStatus = HTTPStatus.OK, cookie: str | None = None) -> None:
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        if cookie:
            self.send_header("Set-Cookie", cookie)
        self.end_headers()
        self.wfile.write(body)

    def redirect(self, location: str) -> None:
        self.send_response(HTTPStatus.FOUND)
        self.send_header("Location", location)
        self.end_headers()

    def is_served_path(self) -> bool:
        requested = Path(self.translate_path(self.path)).resolve()
        return any(requested.is_relative_to(REPO_ROOT / directory) for directory in SERVED_DIRECTORIES)

    # noinspection PyPep8Naming
    def do_GET(self) -> None:
        if not self.is_pairing_route() and not self.is_trusted():
            self.turn_away()
            return
        if self.route in SHORT_PATHS:
            query = urlparse(self.path).query
            self.redirect(SHORT_PATHS[self.route] + (f"?{query}" if query else ""))
            return
        answer = self.api_answer()
        if answer is not None:
            self.send_json(answer)
            return
        if not self.is_served_path():
            self.send_error(HTTPStatus.NOT_FOUND)
            return
        super().do_GET()

    def api_answer(self) -> dict | None:
        answers = {
            "/api/report": lambda: build_report(read_trials(trials_path())).to_json(),
            "/api/layout": lambda: {"layout": read_json(approved_layout_path())},
            "/api/proposal": lambda: {"proposal": read_json(proposal_path())},
            "/api/time": lambda: {"ms": server_time_ms()},
            "/api/version": lambda: {
                "reload": LIVE.reload_enabled,
                "boot": LIVE.boot_id,
                "version": LIVE.page_version() if LIVE.reload_enabled else None,
                "restartPending": LIVE.restart_pending,
            },
            "/api/status": lambda: {"busy": LIVE.page_is_testing()},
            "/api/remote/device": RELAY.snapshot,
            "/api/pairing": lambda: {
                "code": pairing().current_code(),
                "devices": pairing().describe(),
                "lanUrl": Settings.lan_url,
            },
            "/api/remote/frames": lambda: {
                "frames": RELAY.frames_since(float(parse_qs(urlparse(self.path).query).get("since", ["0"])[0]))
            },
        }
        answer = answers.get(self.route)
        return answer() if answer else None

    # noinspection PyPep8Naming
    def do_POST(self) -> None:
        if self.route == "/api/pair":
            self.pair_device()
            return
        if not self.is_trusted():
            self.turn_away()
            return
        body = self.read_json_body()
        state = body if isinstance(body, dict) else {}
        handled = self.post_answer(state)
        if handled is None:
            self.save_record(body)
            return
        self.send_json(handled)

    def post_answer(self, state: dict) -> dict | None:
        if self.route == REMOTE_UPLOAD:
            return {
                "saved": True,
                "wanted": RELAY.accept(state),
                "version": LIVE.page_version() if LIVE.reload_enabled else None,
                "testing": LIVE.page_is_testing(),
            }
        if self.route == "/api/proposal/applied":
            return {"applied": mark_proposal_applied()}
        if self.route == "/api/remote/control":
            RELAY.want(camera=state.get("camera"), running=state.get("running"), watching=state.get("watching"))
            return {"saved": True}
        if self.route == "/api/page-state":
            if isinstance(state.get("page"), str):
                LIVE.report_page_state(state["page"], testing=state.get("testing") is True)
            return {"saved": True}
        if self.route == "/api/restart-pending":
            LIVE.restart_pending = True
            return {"saved": True}
        if self.route == "/api/unpair":
            return {"unpaired": pairing().unpair(state.get("deviceId"))}
        return None

    def save_record(self, body: object) -> None:
        if self.route == "/api/trials" and is_valid_trial(body):
            append_trial(body)
        elif self.route == "/api/layout" and is_valid_layout(body):
            save_approved_layout(body)
        elif self.route in {"/api/trials", "/api/layout"}:
            self.send_error(HTTPStatus.BAD_REQUEST)
            return
        else:
            self.send_error(HTTPStatus.NOT_FOUND)
            return
        self.send_json({"saved": True})

    def pair_device(self) -> None:
        body = self.read_json_body()
        state = body if isinstance(body, dict) else {}
        token = pairing().pair(state.get("code"), state.get("name"))
        if token is None:
            self.send_json({"paired": False}, HTTPStatus.FORBIDDEN)
            return
        cookie = f"{TOKEN_COOKIE}={token}; Max-Age={TOKEN_COOKIE_SECONDS}; Path=/; Secure; HttpOnly; SameSite=Strict"
        self.send_json({"paired": True}, cookie=cookie)


class LocalHandler(CoachHandler):
    trusted_without_pairing = True


class LanHandler(CoachHandler):
    trusted_without_pairing = False


class LanServer(ThreadingHTTPServer):
    def __init__(self, access: LanAccess) -> None:
        super().__init__((access.listen_host, access.listen_port), LanHandler)
        self.allowed_clients = access.allowed_clients

    def verify_request(self, request: object, client_address: tuple[str, int]) -> bool:
        return not self.allowed_clients or client_address[0] in self.allowed_clients


def start_lan_server(access: LanAccess) -> LanServer:
    server = LanServer(access)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def serve(port: int, open_browser: bool, access: LanAccess | None) -> None:
    server = ThreadingHTTPServer(("127.0.0.1", port), LocalHandler)
    url = f"http://localhost:{port}/"
    print(f"KeyFit coach at {url} (data in {pairing().path.parent}); Ctrl-C stops it.", flush=True)
    if access is not None:
        start_lan_server(access)
        Settings.lan_url = access.public_url.rstrip("/")
        print(
            f"Also at {Settings.lan_url}/ (iPad: {Settings.lan_url}/ipad) for paired devices."
            f" Pairing code: {pairing().current_code()} (on the coach page too).",
            flush=True,
        )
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


def lan_access(url: str | None, listen: str | None, allowed: list[str]) -> LanAccess | None:
    if url is None or listen is None:
        return None
    host, port = listen.rsplit(":", 1)
    return LanAccess(public_url=url, listen_host=host, listen_port=int(port), allowed_clients=frozenset(allowed))


def has_matching_lan_options(url: str | None, listen: str | None) -> bool:
    if url is None and listen is None:
        return True
    return url is not None and listen is not None and listen.rsplit(":", 1)[-1].isdigit()


def main() -> None:
    parser = argparse.ArgumentParser(prog="keyfit-coach", description="KeyFit coach for the Thumb Fit split keyboard.")
    parser.add_argument("command", nargs="?", choices=["serve", "report"], default="serve")
    parser.add_argument("--port", type=int, default=DEFAULT_PORT)
    parser.add_argument("--no-browser", action="store_true", help="do not open Chrome")
    parser.add_argument("--reload", action="store_true", help="restart on code changes and reload open pages, never mid-test")
    parser.add_argument(
        "--ipad-url", help="HTTPS address of the coach on the home network, e.g. https://keyfit.example.com (a proxy)"
    )
    parser.add_argument("--ipad-listen", help="HOST:PORT on this Mac the proxy forwards to, e.g. 192.168.1.50:8766")
    parser.add_argument("--ipad-allow", action="append", default=[], help="only this client address may connect (repeatable)")
    args = parser.parse_args()
    if args.command == "report":
        print(format_report(build_report(read_trials(trials_path()))))
        return
    if not has_matching_lan_options(args.ipad_url, args.ipad_listen):
        parser.error("--ipad-url and --ipad-listen HOST:PORT go together")
    access = lan_access(args.ipad_url, args.ipad_listen, args.ipad_allow)
    if args.reload:
        run_with_reload([argument for argument in sys.argv[1:] if argument != "--reload"], args.port, REPO_ROOT)
        return
    LIVE.reload_enabled = os.environ.get(RELOAD_ENV) == "1"
    serve(args.port, not args.no_browser, access)
