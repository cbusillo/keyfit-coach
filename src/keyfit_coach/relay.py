from __future__ import annotations

import secrets
import threading
import time
from collections import deque

MAX_FRAMES = 6000
CODE_DIGITS = 6


def server_time_ms() -> float:
    return time.time() * 1000


class RemoteRelay:
    def __init__(self) -> None:
        self.lock = threading.Lock()
        self.code: str | None = None
        self.frames: deque[dict] = deque(maxlen=MAX_FRAMES)

    def start(self) -> str:
        with self.lock:
            code = f"{secrets.randbelow(10**CODE_DIGITS):0{CODE_DIGITS}d}"
            self.code = code
            self.frames.clear()
            return code

    def stop(self) -> None:
        with self.lock:
            self.code = None
            self.frames.clear()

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

    def frames_since(self, server_ms: float) -> list[dict]:
        with self.lock:
            return [frame for frame in self.frames if frame["t"] > server_ms]
