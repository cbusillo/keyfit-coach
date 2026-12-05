from __future__ import annotations

import json
import os
from datetime import UTC, datetime
from pathlib import Path
from typing import TypeGuard

DEFAULT_DATA_DIR = Path.home() / "Library/Application Support/keyfit-coach"
TRIAL_KINDS = {"thumb", "lesson", "posture", "tapHold"}


def data_dir() -> Path:
    return Path(os.environ.get("KEYFIT_COACH_DATA", DEFAULT_DATA_DIR))


def trials_path() -> Path:
    return data_dir() / "trials.jsonl"


def approved_layout_path() -> Path:
    return data_dir() / "approved-layout.json"


def proposal_path() -> Path:
    return data_dir() / "proposal.json"


def paired_devices_path() -> Path:
    return data_dir() / "paired-devices.json"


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
    return isinstance(trial, dict) and trial.get("kind") in TRIAL_KINDS and isinstance(trial.get("session"), str)


def is_valid_layout(layout: object) -> TypeGuard[dict]:
    if not isinstance(layout, dict) or not isinstance(layout.get("layers"), list) or not layout["layers"]:
        return False
    return all(is_valid_layer(layer) for layer in layout["layers"])


def is_valid_layer(layer: object) -> bool:
    if not isinstance(layer, dict) or not isinstance(layer.get("name"), str) or not isinstance(layer.get("grid"), list):
        return False
    return all(isinstance(row, list) and all(isinstance(code, str) for code in row) for row in layer["grid"])
