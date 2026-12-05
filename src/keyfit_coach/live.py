from __future__ import annotations

import hashlib
import threading
import time
import uuid
from pathlib import Path

WATCHED_PAGE_DIRECTORIES = ("web", "layout", "firmware")
WATCHED_PAGE_SUFFIXES = {".html", ".js", ".css", ".json", ".c"}
BUSY_HEARTBEAT_SECONDS = 15


def files_fingerprint(root: Path, directories: tuple[str, ...], suffixes: set[str]) -> str:
    digest = hashlib.sha256()
    for directory in directories:
        for path in sorted((root / directory).rglob("*")):
            if path.suffix in suffixes and path.is_file():
                digest.update(f"{path.relative_to(root)}:{path.stat().st_mtime_ns}".encode())
    return digest.hexdigest()[:16]


class LiveState:
    def __init__(self, root: Path) -> None:
        self.root = root
        self.boot_id = uuid.uuid4().hex[:8]
        self.reload_enabled = False
        self.restart_pending = False
        self.lock = threading.Lock()
        self.page_busy_until = 0.0
        self.page_testing_until = 0.0

    def page_version(self) -> str:
        return files_fingerprint(self.root, WATCHED_PAGE_DIRECTORIES, WATCHED_PAGE_SUFFIXES)

    def report_page_state(self, busy: bool, testing: bool = False) -> None:
        until = time.monotonic() + BUSY_HEARTBEAT_SECONDS
        with self.lock:
            self.page_busy_until = until if busy else 0.0
            self.page_testing_until = until if testing else 0.0

    def page_is_busy(self) -> bool:
        with self.lock:
            return time.monotonic() < self.page_busy_until

    def page_is_testing(self) -> bool:
        with self.lock:
            return time.monotonic() < self.page_testing_until
