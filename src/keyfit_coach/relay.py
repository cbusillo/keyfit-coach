from __future__ import annotations

import re
import threading
import time
from collections import deque
from dataclasses import dataclass, field

MAX_FRAMES = 6000
PREVIEW_PREFIX = "data:image/jpeg;base64,"
MAX_PREVIEW_CHARACTERS = 60_000
MAX_CAMERAS = 8
MAX_DEVICES = 4
MAX_NAME_LENGTH = 40
DEVICE_FRESH_MS = 5000
WATCHING = ("right", "left", "both")
VIEWS = ("top", "front")
PROBLEMS = ("muted", "paused", "noFrames", "black")
DELEGATES = ("GPU", "CPU")
MAX_ERROR_LENGTH = 200
DEVICE_ID = re.compile(r"^[A-Za-z0-9-]{8,64}$")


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
        "cameraOpen": state.get("cameraOpen") is True,
        "health": camera_health(state.get("health")),
        "current": state.get("current") if isinstance(state.get("current"), str) else None,
        "needsTap": state.get("needsTap") is True,
        "watching": state.get("watching") if state.get("watching") in WATCHING else None,
        "zoom": zoom_range(state.get("zoom")),
        "cameras": [
            {"deviceId": str(camera.get("deviceId", "")), "label": str(camera.get("label", ""))}
            for camera in cameras[:MAX_CAMERAS]
            if isinstance(camera, dict)
        ],
    }


def number(value: object) -> float | None:
    if isinstance(value, bool) or not isinstance(value, int | float):
        return None
    return float(value)


def zoom_range(zoom: object) -> dict | None:
    if not isinstance(zoom, dict):
        return None
    checked = {name: number(zoom.get(name)) for name in ("min", "max", "step", "value")}
    if None in (checked["min"], checked["max"]) or checked["min"] >= checked["max"]:
        return None
    return checked


def camera_setup(setup: object) -> dict | None:
    if not isinstance(setup, dict):
        return None
    lens = setup.get("lens")
    return {"lens": lens[:MAX_NAME_LENGTH] if isinstance(lens, str) else None, "zoom": number(setup.get("zoom"))}


def stage_times(timing: object, received_at: float) -> dict | None:
    if not isinstance(timing, dict):
        return None
    stages = {name: number(timing.get(name)) for name in ("capturedAt", "processedAt", "sentAt", "inferenceMs", "lastUploadMs")}
    return {**stages, "receivedAt": received_at}


def camera_health(health: object) -> dict | None:
    if not isinstance(health, dict):
        return None
    error = health.get("error")
    return {
        "framesPerSecond": number(health.get("framesPerSecond")),
        "luma": number(health.get("luma")),
        "firstLuma": number(health.get("firstLuma")),
        "problem": health.get("problem") if health.get("problem") in PROBLEMS else None,
        "error": error[:MAX_ERROR_LENGTH] if isinstance(error, str) else None,
        "delegate": health.get("delegate") if health.get("delegate") in DELEGATES else None,
    }


@dataclass
class CameraDevice:
    name: str
    seen_at: float
    state: dict | None = None
    preview: dict | None = None
    timing: dict | None = None
    wanted: dict = field(default_factory=dict)

    def is_fresh(self) -> bool:
        return server_time_ms() - self.seen_at < DEVICE_FRESH_MS


def camera_lag_ms(timing: dict | None) -> float | None:
    captured_at = number((timing or {}).get("capturedAt"))
    return round(server_time_ms() - captured_at) if captured_at is not None else None


class RemoteRelay:
    def __init__(self) -> None:
        self.lock = threading.Lock()
        self.frames: deque[dict] = deque(maxlen=MAX_FRAMES)
        self.devices: dict[str, CameraDevice] = {}

    def accept(self, body: dict) -> dict | None:
        device_id = body.get("deviceId")
        if not isinstance(device_id, str) or not DEVICE_ID.match(device_id):
            return None
        with self.lock:
            device = self.known_device(device_id, body.get("name"), body.get("view"))
            self.take_frames(device_id, body.get("view"), body.get("frames"), camera_setup(body.get("setup")))
            self.take_preview(device, body.get("preview"))
            self.take_device_state(device, body.get("device"))
            self.take_local_change(device, body.get("localChange"))
            device.timing = stage_times(body.get("timing"), server_time_ms()) or device.timing
            return dict(device.wanted)

    def known_device(self, device_id: str, name: object, view: object) -> CameraDevice:
        label = name.strip()[:MAX_NAME_LENGTH] if isinstance(name, str) and name.strip() else "Camera"
        device = self.devices.get(device_id)
        if device is None:
            self.forget_oldest_devices()
            device = CameraDevice(name=label, seen_at=server_time_ms(), wanted={"view": view if view in VIEWS else "front"})
            self.devices[device_id] = device
        device.name = label
        device.seen_at = server_time_ms()
        return device

    def forget_oldest_devices(self) -> None:
        while len(self.devices) >= MAX_DEVICES:
            oldest = min(self.devices, key=lambda device_id: self.devices[device_id].seen_at)
            del self.devices[oldest]

    def take_frames(self, device_id: str, view: object, frames: object, setup: dict | None) -> None:
        if view not in VIEWS or not isinstance(frames, list):
            return
        for frame in frames:
            if isinstance(frame, dict) and isinstance(frame.get("t"), int | float):
                self.frames.append(
                    {"t": frame["t"], "view": view, "deviceId": device_id, "setup": setup, "posture": frame.get("posture")}
                )

    @staticmethod
    def take_preview(device: CameraDevice, image: object) -> None:
        if isinstance(image, str) and image.startswith(PREVIEW_PREFIX) and len(image) <= MAX_PREVIEW_CHARACTERS:
            device.preview = {"image": image, "at": server_time_ms()}

    @staticmethod
    def take_device_state(device: CameraDevice, state: object) -> None:
        checked = device_state(state)
        if checked is not None:
            device.state = checked

    @staticmethod
    def take_local_change(device: CameraDevice, change: object) -> None:
        if not isinstance(change, dict):
            return
        if isinstance(change.get("running"), bool):
            device.wanted["running"] = change["running"]
        if isinstance(change.get("camera"), str):
            device.wanted["camera"] = change["camera"]

    def want(self, device_id: object, wish: dict) -> bool:
        with self.lock:
            device = self.devices.get(device_id) if isinstance(device_id, str) else None
            if device is None:
                return False
            if wish.get("watching") in WATCHING:
                device.wanted["watching"] = wish["watching"]
            if wish.get("view") in VIEWS:
                device.wanted["view"] = wish["view"]
            if isinstance(wish.get("camera"), str) and wish["camera"] != device.wanted.get("camera"):
                device.wanted["camera"] = wish["camera"]
                device.wanted.pop("zoom", None)
            name = wish.get("name")
            if isinstance(name, str) and name.strip():
                device.wanted["name"] = name.strip()[:MAX_NAME_LENGTH]
            if number(wish.get("zoom")) is not None:
                device.wanted["zoom"] = number(wish["zoom"])
            if isinstance(wish.get("running"), bool):
                device.wanted["running"] = wish["running"]
            return True

    def snapshot(self) -> dict:
        with self.lock:
            return {
                "devices": [
                    {
                        "deviceId": device_id,
                        "name": device.name,
                        "state": device.state,
                        "preview": device.preview,
                        "timing": device.timing,
                        "lagMs": camera_lag_ms(device.timing),
                        "wanted": dict(device.wanted),
                    }
                    for device_id, device in self.devices.items()
                    if device.is_fresh()
                ]
            }

    def frames_since(self, server_ms: float) -> list[dict]:
        with self.lock:
            return [frame for frame in self.frames if frame["t"] > server_ms]
