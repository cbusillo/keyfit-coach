from __future__ import annotations

import json
import statistics
from collections import defaultdict
from dataclasses import asdict, dataclass
from pathlib import Path

RECENT_ATTEMPTS = 10


@dataclass(frozen=True)
class ThumbPosition:
    side: str
    angle: int
    presses: int
    first_try_rate: float
    median_ms: float
    ms_per_correct_press: float


@dataclass(frozen=True)
class LessonItem:
    item: str
    attempts: int
    error_rate: float
    recent_median_ms: float
    layer: str | None
    recent_layer_median_ms: float | None
    recent: list[tuple[int, int]]


@dataclass(frozen=True)
class Report:
    sessions: int
    thumb_positions: list[ThumbPosition]
    lesson_items: list[LessonItem]

    def to_json(self) -> dict:
        return asdict(self)


def read_trials(trials_path: Path) -> list[dict]:
    if not trials_path.exists():
        return []
    return [json.loads(line) for line in trials_path.read_text().splitlines() if line.strip()]


def rank_thumb_positions(trials: list[dict]) -> list[ThumbPosition]:
    by_position: dict[tuple[str, int], list[dict]] = defaultdict(list)
    for trial in trials:
        if trial.get("kind") == "thumb":
            by_position[(trial["side"], trial["angle"])].append(trial)
    positions = [summarize_thumb_position(side, angle, group) for (side, angle), group in by_position.items()]
    return sorted(positions, key=lambda position: (position.side, position.ms_per_correct_press))


def summarize_thumb_position(side: str, angle: int, trials: list[dict]) -> ThumbPosition:
    first_try_rate = sum(1 for trial in trials if not trial["misses"]) / len(trials)
    median_ms = statistics.median(trial["ms"] for trial in trials)
    return ThumbPosition(
        side=side,
        angle=angle,
        presses=len(trials),
        first_try_rate=round(first_try_rate, 3),
        median_ms=round(median_ms),
        ms_per_correct_press=round(median_ms / max(first_try_rate, 0.05)),
    )


def summarize_lesson_items(trials: list[dict]) -> list[LessonItem]:
    by_item: dict[str, list[dict]] = defaultdict(list)
    for trial in trials:
        if trial.get("kind") == "lesson":
            by_item[trial["item"]].append(trial)
    return sorted((summarize_lesson_item(item, group) for item, group in by_item.items()), key=lambda item: -item.recent_median_ms)


def summarize_lesson_item(item: str, trials: list[dict]) -> LessonItem:
    recent = trials[-RECENT_ATTEMPTS:]
    layer_times = [trial["layerMs"] for trial in recent if trial.get("layerMs") is not None]
    return LessonItem(
        item=item,
        attempts=len(trials),
        error_rate=round(sum(1 for trial in trials if trial["errors"]) / len(trials), 3),
        recent_median_ms=round(statistics.median(trial["ms"] for trial in recent)),
        layer=trials[-1].get("layer"),
        recent_layer_median_ms=round(statistics.median(layer_times)) if layer_times else None,
        recent=[(trial["ms"], trial["errors"]) for trial in recent],
    )


def build_report(trials: list[dict]) -> Report:
    return Report(
        sessions=len({trial["session"] for trial in trials}),
        thumb_positions=rank_thumb_positions(trials),
        lesson_items=summarize_lesson_items(trials),
    )


def format_report(report: Report) -> str:
    lines = [f"{report.sessions} sessions", "", "Thumb keys, best first (time per correct press = median / first-try rate)"]
    for position in report.thumb_positions:
        lines.append(
            f"  {position.side:<5} {position.angle:>3} deg  {position.ms_per_correct_press:>5} ms per correct press"
            f"  median {position.median_ms:>5} ms  first try {position.first_try_rate:.0%}  ({position.presses} presses)"
        )
    lines += ["", "Lesson items, slowest first"]
    for item in report.lesson_items:
        layer = f"  via {item.layer}: {item.recent_layer_median_ms} ms after the layer key" if item.layer else ""
        lines.append(
            f"  {item.item:<14} {item.recent_median_ms:>5} ms  errors {item.error_rate:.0%}  ({item.attempts} tries){layer}"
        )
    return "\n".join(lines)
