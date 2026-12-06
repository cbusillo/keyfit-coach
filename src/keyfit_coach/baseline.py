from __future__ import annotations

import statistics
from collections import defaultdict
from dataclasses import dataclass


@dataclass(frozen=True)
class BaselineRun:
    at: str
    keyboard: str
    words_per_minute: float
    accuracy: float


@dataclass(frozen=True)
class BaselineKey:
    keyboard: str
    character: str
    presses: int
    error_rate: float
    median_ms: float | None


def baseline_runs(trials: list[dict]) -> list[BaselineRun]:
    return [
        BaselineRun(
            at=str(trial.get("at", "")),
            keyboard=str(trial.get("keyboard", "")),
            words_per_minute=float(trial.get("wordsPerMinute", 0)),
            accuracy=float(trial.get("accuracy", 0)),
        )
        for trial in trials
        if trial.get("kind") == "baseline"
    ]


def baseline_keys(trials: list[dict]) -> list[BaselineKey]:
    by_key: dict[tuple[str, str], list[dict]] = defaultdict(list)
    for trial in trials:
        if trial.get("kind") == "baseKey" and isinstance(trial.get("expected"), str):
            by_key[(str(trial.get("keyboard", "")), trial["expected"])].append(trial)
    keys = [summarize_key(keyboard, character, presses) for (keyboard, character), presses in by_key.items()]
    return sorted(keys, key=lambda key: -(key.median_ms or 0))


def summarize_key(keyboard: str, character: str, presses: list[dict]) -> BaselineKey:
    times = [press["ms"] for press in presses if isinstance(press.get("ms"), int | float)]
    mistakes = sum(1 for press in presses if not press.get("correct"))
    return BaselineKey(
        keyboard=keyboard,
        character=character,
        presses=len(presses),
        error_rate=round(mistakes / len(presses), 3),
        median_ms=round(statistics.median(times)) if times else None,
    )
