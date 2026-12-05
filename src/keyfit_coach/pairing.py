from __future__ import annotations

import hashlib
import json
import secrets
import threading
import time
from dataclasses import asdict, dataclass
from pathlib import Path

CODE_DIGITS = 6
CODE_LIFETIME_SECONDS = 600
MAX_FAILED_ATTEMPTS = 5
LOCKOUT_SECONDS = 60
TOKEN_BYTES = 32
MAX_NAME_LENGTH = 60
REQUEST_LIFETIME_SECONDS = 600
MAX_WAITING_REQUESTS = 5
TAG_DIGITS = 2


@dataclass(frozen=True)
class PairedDevice:
    device_id: str
    name: str
    paired_at: float


@dataclass
class PairRequest:
    request_id: str
    name: str
    tag: str
    asked_at: float
    token: str | None = None
    denied: bool = False


@dataclass(frozen=True)
class PairAnswer:
    state: str
    token: str | None = None


def device_name(name: object) -> str:
    return name.strip()[:MAX_NAME_LENGTH] if isinstance(name, str) and name.strip() else "Device"


def token_hash(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


class Pairing:
    def __init__(self, path: Path) -> None:
        self.path = path
        self.lock = threading.Lock()
        self.code: str | None = None
        self.code_expires = 0.0
        self.failed_attempts = 0
        self.locked_until = 0.0
        self.requests: dict[str, PairRequest] = {}

    def read_devices(self) -> dict[str, dict]:
        return json.loads(self.path.read_text()) if self.path.exists() else {}

    def write_devices(self, devices: dict[str, dict]) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self.path.write_text(json.dumps(devices, indent=1) + "\n")

    def current_code(self) -> str:
        with self.lock:
            if self.code is not None and time.monotonic() <= self.code_expires:
                return self.code
            code = f"{secrets.randbelow(10**CODE_DIGITS):0{CODE_DIGITS}d}"
            self.code = code
            self.code_expires = time.monotonic() + CODE_LIFETIME_SECONDS
            return code

    def pair(self, code: object, name: object) -> str | None:
        with self.lock:
            if time.monotonic() < self.locked_until:
                return None
            if not self.matches_current_code(code):
                self.count_failed_attempt()
                return None
            self.code = None
            self.failed_attempts = 0
            return self.add_device(device_name(name))

    def add_device(self, name: str) -> str:
        token = secrets.token_urlsafe(TOKEN_BYTES)
        devices = self.read_devices()
        devices[token_hash(token)] = {"name": name, "paired_at": time.time()}
        self.write_devices(devices)
        return token

    def ask(self, name: object) -> tuple[str, PairRequest] | None:
        with self.lock:
            self.forget_old_requests()
            if len(self.requests) >= MAX_WAITING_REQUESTS:
                return None
            secret = secrets.token_urlsafe(TOKEN_BYTES)
            request = PairRequest(
                request_id=secrets.token_hex(6),
                name=device_name(name),
                tag=f"{secrets.randbelow(10**TAG_DIGITS):0{TAG_DIGITS}d}",
                asked_at=time.monotonic(),
            )
            self.requests[secret] = request
            return secret, request

    def answer(self, secret: object) -> PairAnswer:
        if not isinstance(secret, str):
            return PairAnswer("unknown")
        with self.lock:
            self.forget_old_requests()
            request = self.requests.get(secret)
            if request is None:
                return PairAnswer("unknown")
            if request.denied or request.token is not None:
                del self.requests[secret]
                return PairAnswer("denied") if request.denied else PairAnswer("approved", request.token)
            return PairAnswer("waiting")

    def waiting_requests(self) -> list[dict]:
        with self.lock:
            self.forget_old_requests()
            return [
                {"requestId": request.request_id, "name": request.name, "tag": request.tag}
                for request in self.requests.values()
                if request.token is None and not request.denied
            ]

    def approve(self, request_id: object) -> bool:
        with self.lock:
            request = self.find_request(request_id)
            if request is None:
                return False
            request.token = self.add_device(f"{request.name} {request.tag}")
            return True

    def deny(self, request_id: object) -> bool:
        with self.lock:
            request = self.find_request(request_id)
            if request is None:
                return False
            request.denied = True
            return True

    def find_request(self, request_id: object) -> PairRequest | None:
        for request in self.requests.values():
            if request.request_id == request_id and request.token is None and not request.denied:
                return request
        return None

    def forget_old_requests(self) -> None:
        oldest_allowed = time.monotonic() - REQUEST_LIFETIME_SECONDS
        self.requests = {secret: request for secret, request in self.requests.items() if request.asked_at >= oldest_allowed}

    def matches_current_code(self, code: object) -> bool:
        if not isinstance(code, str) or self.code is None or time.monotonic() > self.code_expires:
            return False
        return secrets.compare_digest(code.strip(), self.code)

    def count_failed_attempt(self) -> None:
        self.failed_attempts += 1
        if self.failed_attempts >= MAX_FAILED_ATTEMPTS:
            self.locked_until = time.monotonic() + LOCKOUT_SECONDS
            self.failed_attempts = 0

    def is_paired(self, token: str | None) -> bool:
        if not token:
            return False
        with self.lock:
            return token_hash(token) in self.read_devices()

    def devices(self) -> list[PairedDevice]:
        with self.lock:
            return [
                PairedDevice(device_id=hashed[:12], name=device["name"], paired_at=device["paired_at"])
                for hashed, device in self.read_devices().items()
            ]

    def unpair(self, device_id: object) -> bool:
        if not isinstance(device_id, str) or not device_id:
            return False
        with self.lock:
            devices = self.read_devices()
            matches = [hashed for hashed in devices if hashed.startswith(device_id)]
            for hashed in matches:
                del devices[hashed]
            self.write_devices(devices)
            return bool(matches)

    def describe(self) -> list[dict]:
        return [asdict(device) for device in self.devices()]
