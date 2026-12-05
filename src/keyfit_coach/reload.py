from __future__ import annotations

import json
import os
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

from .live import files_fingerprint

RELOAD_ENV = "KEYFIT_COACH_RELOADING"
POLL_SECONDS = 0.5
STATUS_TIMEOUT_SECONDS = 1
STOP_TIMEOUT_SECONDS = 5
SERVER_CODE = (("src",), {".py"})


def server_code_version(root: Path) -> str:
    return files_fingerprint(root, *SERVER_CODE)


def coach_is_busy(port: int) -> bool:
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/api/status", timeout=STATUS_TIMEOUT_SECONDS) as response:
            return bool(json.load(response)["busy"])
    except OSError:
        return False


def announce_restart_pending(port: int) -> None:
    request = urllib.request.Request(f"http://127.0.0.1:{port}/api/restart-pending", data=b"{}", method="POST")
    try:
        urllib.request.urlopen(request, timeout=STATUS_TIMEOUT_SECONDS).close()
    except OSError:
        return


def start_server(server_args: list[str]) -> subprocess.Popen:
    return subprocess.Popen([sys.executable, "-m", "keyfit_coach", *server_args], env={**os.environ, RELOAD_ENV: "1"})


def stop_server(server: subprocess.Popen) -> None:
    server.terminate()
    try:
        server.wait(timeout=STOP_TIMEOUT_SECONDS)
    except subprocess.TimeoutExpired:
        server.kill()
        server.wait()


def wait_for_code_change(root: Path, seen: str) -> None:
    while server_code_version(root) == seen:
        time.sleep(POLL_SECONDS)


def watch(server: subprocess.Popen, root: Path, port: int) -> None:
    seen = server_code_version(root)
    announced = False
    while server.poll() is None:
        time.sleep(POLL_SECONDS)
        if server_code_version(root) == seen:
            continue
        if coach_is_busy(port):
            if not announced:
                print("Code changed; the coach restarts when the camera session or test ends.", flush=True)
                announce_restart_pending(port)
                announced = True
            continue
        print("Code changed; restarting the coach.", flush=True)
        stop_server(server)
        return
    print("The coach stopped with an error; fix it and save, and it starts again.", flush=True)
    wait_for_code_change(root, seen)


def run(server_args: list[str], port: int, root: Path) -> None:
    args = server_args
    server: subprocess.Popen | None = None
    try:
        while True:
            server = start_server(args)
            args = [*server_args, "--no-browser"]
            watch(server, root, port)
    except KeyboardInterrupt:
        if server is not None:
            stop_server(server)
