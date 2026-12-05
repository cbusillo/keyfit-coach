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
        self.testing_until: dict[str, float] = {}

    def page_version(self) -> str:
        return files_fingerprint(self.root, WATCHED_PAGE_DIRECTORIES, WATCHED_PAGE_SUFFIXES)

    def report_page_state(self, page: str, testing: bool) -> None:
        with self.lock:
            if testing:
                self.testing_until[page] = time.monotonic() + BUSY_HEARTBEAT_SECONDS
            else:
                self.testing_until.pop(page, None)

    def page_is_testing(self) -> bool:
        now = time.monotonic()
        with self.lock:
            return any(until > now for until in self.testing_until.values())
