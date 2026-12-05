from __future__ import annotations

import secrets
import threading
import time
from collections import deque

MAX_FRAMES = 6000
CODE_DIGITS = 6
PREVIEW_PREFIX = "data:image/jpeg;base64,"
MAX_PREVIEW_CHARACTERS = 60_000
MAX_CAMERAS = 8
WATCHING = ("right", "left", "both")


def server_time_ms() -> float:
    return time.time() * 1000


def device_state(state: object) -> dict | None:
    if not isinstance(state, dict):
        return None
    cameras = state.get("cameras")
    if not isinstance(cameras, list):
        cameras = []
    return {
        "running": state.get("running") is True,
        "current": state.get("current") if isinstance(state.get("current"), str) else None,
        "needsTap": state.get("needsTap") is True,
        "watching": state.get("watching") if state.get("watching") in WATCHING else None,
        "cameras": [
            {"deviceId": str(camera.get("deviceId", "")), "label": str(camera.get("label", ""))}
            for camera in cameras[:MAX_CAMERAS]
            if isinstance(camera, dict)
        ],
    }


class RemoteRelay:
    def __init__(self) -> None:
        self.lock = threading.Lock()
        self.code: str | None = None
        self.frames: deque[dict] = deque(maxlen=MAX_FRAMES)
        self.preview: dict | None = None
        self.device: dict | None = None
        self.wanted: dict = {"camera": None, "running": None}

    def start(self) -> str:
        return self.resume(f"{secrets.randbelow(10**CODE_DIGITS):0{CODE_DIGITS}d}")

    def resume(self, code: str) -> str:
        with self.lock:
            self.code = code
            self.forget_device()
            return code

    def stop(self) -> None:
        with self.lock:
            self.code = None
            self.forget_device()

    def forget_device(self) -> None:
        self.frames.clear()
        self.preview = None
        self.device = None
        self.wanted = {"camera": None, "running": None, "watching": None}

    def is_current(self, code: object) -> bool:
        return isinstance(code, str) and self.code is not None and secrets.compare_digest(code, self.code)

    def accept(self, body: dict) -> dict | None:
        with self.lock:
            if not self.is_current(body.get("code")):
                return None
            self.take_frames(body.get("view"), body.get("frames"))
            self.take_preview(body.get("preview"))
            self.take_device_state(body.get("device"))
            self.take_local_change(body.get("localChange"))
            return dict(self.wanted)

    def take_frames(self, view: object, frames: object) -> None:
        if not isinstance(view, str) or not isinstance(frames, list):
            return
        for frame in frames:
            if isinstance(frame, dict) and isinstance(frame.get("t"), int | float):
                self.frames.append({"t": frame["t"], "view": view, "posture": frame.get("posture")})

    def take_preview(self, image: object) -> None:
        if isinstance(image, str) and image.startswith(PREVIEW_PREFIX) and len(image) <= MAX_PREVIEW_CHARACTERS:
            self.preview = {"image": image, "at": server_time_ms()}

    def take_device_state(self, state: object) -> None:
        checked = device_state(state)
        if checked is not None:
            self.device = {**checked, "at": server_time_ms()}

    def take_local_change(self, change: object) -> None:
        if not isinstance(change, dict):
            return
        if isinstance(change.get("running"), bool):
            self.wanted["running"] = change["running"]
        if isinstance(change.get("camera"), str):
            self.wanted["camera"] = change["camera"]

    def want(self, camera: object = None, running: object = None, watching: object = None) -> None:
        with self.lock:
            if watching in WATCHING:
                self.wanted["watching"] = watching
            if isinstance(camera, str):
                self.wanted["camera"] = camera
            if isinstance(running, bool):
                self.wanted["running"] = running

    def snapshot(self) -> dict:
        with self.lock:
            return {"preview": self.preview, "device": self.device, "wanted": dict(self.wanted)}

    def frames_since(self, server_ms: float) -> list[dict]:
        with self.lock:
            return [frame for frame in self.frames if frame["t"] > server_ms]
