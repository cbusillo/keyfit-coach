from __future__ import annotations

import secrets
import threading
import time
from collections import deque

MAX_FRAMES = 6000
CODE_DIGITS = 6
PREVIEW_PREFIX = "data:image/jpeg;base64,"
MAX_PREVIEW_CHARACTERS = 60_000


def server_time_ms() -> float:
    return time.time() * 1000


class RemoteRelay:
    def __init__(self) -> None:
        self.lock = threading.Lock()
        self.code: str | None = None
        self.frames: deque[dict] = deque(maxlen=MAX_FRAMES)
        self.preview: dict | None = None

    def start(self) -> str:
        with self.lock:
            code = f"{secrets.randbelow(10**CODE_DIGITS):0{CODE_DIGITS}d}"
            self.code = code
            self.frames.clear()
            self.preview = None
            return code

    def stop(self) -> None:
        with self.lock:
            self.code = None
            self.frames.clear()
            self.preview = None

    def accept(self, code: object, view: object, frames: object) -> bool:
        if not isinstance(code, str) or not isinstance(view, str) or not isinstance(frames, list):
            return False
        with self.lock:
            if self.code is None or not secrets.compare_digest(code, self.code):
                return False
            for frame in frames:
                if isinstance(frame, dict) and isinstance(frame.get("t"), int | float):
                    self.frames.append({"t": frame["t"], "view": view, "posture": frame.get("posture")})
            return True

    def accept_preview(self, code: object, image: object) -> bool:
        if not isinstance(code, str) or not isinstance(image, str):
            return False
        if not image.startswith(PREVIEW_PREFIX) or len(image) > MAX_PREVIEW_CHARACTERS:
            return False
        with self.lock:
            if self.code is None or not secrets.compare_digest(code, self.code):
                return False
            self.preview = {"image": image, "at": server_time_ms()}
            return True

    def latest_preview(self) -> dict | None:
        with self.lock:
            return self.preview

    def frames_since(self, server_ms: float) -> list[dict]:
        with self.lock:
            return [frame for frame in self.frames if frame["t"] > server_ms]
