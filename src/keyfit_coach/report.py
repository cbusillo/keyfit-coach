from __future__ import annotations

import json
import statistics
from collections import defaultdict
from collections.abc import Callable
from dataclasses import asdict, dataclass
from pathlib import Path

from .baseline import BaselineKey, BaselineRun, baseline_keys, baseline_runs
from .thumb_report import (
    TapHoldKey,
    ThumbPosition,
    TrustRow,
    WrongKey,
    rank_thumb_positions,
    tap_hold_keys,
    trust_check,
    wrong_keys,
)

RECENT_ATTEMPTS = 10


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
class PostureGroup:
    label: str
    front_samples: int
    top_samples: int
    thumb_cmc: float | None
    thumb_mcp: float | None
    thumb_ip: float | None
    thumb_spread: float | None
    wrist_sideways: float | None
    wrist_sideways_from: str | None
    wrist_up: float | None
    tip_height_vs_ball: float | None


@dataclass(frozen=True)
class Report:
    sessions: int
    thumb_positions: list[ThumbPosition]
    lesson_items: list[LessonItem]
    posture: list[PostureGroup]
    thumb_misses: list[WrongKey]
    trust_check: list[TrustRow]
    tap_hold: list[TapHoldKey]
    baseline_runs: list[BaselineRun]
    baseline_keys: list[BaselineKey]

    def to_json(self) -> dict:
        return asdict(self)


def read_trials(trials_path: Path) -> list[dict]:
    if not trials_path.exists():
        return []
    return [json.loads(line) for line in trials_path.read_text().splitlines() if line.strip()]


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


def posture_label(sample: dict) -> str:
    if sample["source"] == "ball":
        return "Ball (right)"
    side = sample.get("side") or "right"
    if sample.get("keyKind") == "thumb":
        return f"{side.title()} thumb key {sample['angle']}°"
    return f"{side.title()} finger keys"


def median_or_none(values: list[float]) -> float | None:
    return round(statistics.median(values), 1) if values else None


FRONT_VIEWS = {"front", "side"}


def is_front_view(sample: dict) -> bool:
    return sample.get("view", "side") in FRONT_VIEWS


def ball_rest_heights(samples: list[dict]) -> dict[str, float]:
    by_session: dict[str, list[float]] = defaultdict(list)
    for sample in samples:
        if sample["source"] == "ball" and is_front_view(sample):
            by_session[sample["session"]].append(sample["tip"][1])
    return {session: statistics.median(heights) for session, heights in by_session.items()}


def tip_height_vs_ball(sample: dict, ball_heights: dict[str, float]) -> float | None:
    if sample.get("side", "right") != "right":
        return None
    ball_height = ball_heights.get(sample["session"])
    if ball_height is None or not sample["handLength"]:
        return None
    return (ball_height - sample["tip"][1]) / sample["handLength"]


def summarize_posture(trials: list[dict]) -> list[PostureGroup]:
    samples = [trial for trial in trials if trial.get("kind") == "posture"]
    ball_heights = ball_rest_heights(samples)
    by_label: dict[str, list[dict]] = defaultdict(list)
    for sample in samples:
        by_label[posture_label(sample)].append(sample)
    return [summarize_posture_group(label, group, ball_heights) for label, group in sorted(by_label.items())]


def numbers(samples: list[dict], read: Callable[[dict], object]) -> list[float]:
    return [value for sample in samples if isinstance(value := read(sample), int | float)]


def summarize_posture_group(label: str, samples: list[dict], ball_heights: dict[str, float]) -> PostureGroup:
    front = [sample for sample in samples if is_front_view(sample)]
    top = [sample for sample in samples if not is_front_view(sample)]

    def joint(name: str) -> float | None:
        return median_or_none(numbers(samples, lambda sample: (sample.get("thumb") or {}).get(name)))

    def from_top_else_front(name: str) -> tuple[float | None, str | None]:
        from_top = numbers(top, lambda sample: sample.get(name))
        if from_top:
            return median_or_none(from_top), "iPhone, from above"
        from_front = numbers(front, lambda sample: sample.get(name))
        return median_or_none(from_front), "iPad, rough" if from_front else None

    heights = [height for sample in front if (height := tip_height_vs_ball(sample, ball_heights)) is not None]
    wrist_sideways, wrist_sideways_from = from_top_else_front("wristSideways")
    return PostureGroup(
        label=label,
        front_samples=len(front),
        top_samples=len(top),
        thumb_cmc=joint("cmc"),
        thumb_mcp=joint("mcp"),
        thumb_ip=joint("ip"),
        thumb_spread=from_top_else_front("spread")[0],
        wrist_sideways=wrist_sideways,
        wrist_sideways_from=wrist_sideways_from,
        wrist_up=median_or_none(numbers(front, lambda sample: sample.get("wristUp"))),
        tip_height_vs_ball=round(statistics.median(heights), 2) if heights else None,
    )


def build_report(trials: list[dict]) -> Report:
    return Report(
        sessions=len({trial["session"] for trial in trials}),
        thumb_positions=rank_thumb_positions(trials),
        lesson_items=summarize_lesson_items(trials),
        posture=summarize_posture(trials),
        thumb_misses=wrong_keys(trials),
        trust_check=trust_check(trials),
        tap_hold=tap_hold_keys(trials),
        baseline_runs=baseline_runs(trials),
        baseline_keys=baseline_keys(trials),
    )


def format_report(report: Report) -> str:
    lines = [f"{report.sessions} sessions", "", "Thumb keys, best first (median press time; middle half in brackets)"]
    for position in report.thumb_positions:
        enough = "" if position.enough else "  not enough yet"
        movement = f"  movement {position.median_movement_ms} ms" if position.median_movement_ms is not None else ""
        lines.append(
            f"  {position.side:<5} {position.angle:>3} deg  median {position.median_ms:>5} ms"
            f" [{position.ms_low}-{position.ms_high}]  first try {position.first_try_rate:.0%}"
            f"  ({position.presses} presses){movement}{enough}"
        )
    lines += ["", "Thumb test wrong keys (aimed at, hit)"]
    lines += [f"  {miss.side} {miss.aimed_angle} deg -> {miss.hit}: {miss.count}" for miss in report.thumb_misses]
    lines += ["", "Camera trust check (spread of 20 identical presses against the difference between thumb keys)"]
    lines += [
        f"  {row.view:<6} {row.angle:<18} spread {row.spread} deg, keys differ {row.key_difference} deg: {row.verdict}"
        for row in report.trust_check
    ]
    lines += ["", "Hold keys (likely misfires: a hold, then Backspace within a second)"]
    lines += [f"  {key.key}: {key.uses} uses, {key.holds} holds, {key.likely_misfires} likely misfires" for key in report.tap_hold]
    lines += ["", "Lesson items, slowest first"]
    for item in report.lesson_items:
        layer = f"  via {item.layer}: {item.recent_layer_median_ms} ms after the layer key" if item.layer else ""
        lines.append(
            f"  {item.item:<14} {item.recent_median_ms:>5} ms  errors {item.error_rate:.0%}  ({item.attempts} tries){layer}"
        )
    lines += ["", "Right hand from the camera (medians; one side camera, joint angles within about 5 to 10 degrees)"]
    for group in report.posture:
        lines.append(
            f"  {group.label:<22} thumb base/middle/tip {group.thumb_cmc}/{group.thumb_mcp}/{group.thumb_ip} deg"
            f"  spread {group.thumb_spread}  wrist up {group.wrist_up} (rough) sideways {group.wrist_sideways}"
            f" ({group.wrist_sideways_from})  tip vs ball {group.tip_height_vs_ball} hand lengths"
            f"  ({group.front_samples} iPad, {group.top_samples} iPhone samples)"
        )
    return "\n".join(lines)
