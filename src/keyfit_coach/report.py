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
class PostureGroup:
    label: str
    side_samples: int
    top_samples: int
    thumb_cmc: float | None
    thumb_mcp: float | None
    thumb_ip: float | None
    wrist_extension: float | None
    tip_height_vs_ball: float | None
    thumb_spread: float | None
    wrist_sideways: float | None
    wrist_sideways_from: str | None


@dataclass(frozen=True)
class Report:
    sessions: int
    thumb_positions: list[ThumbPosition]
    lesson_items: list[LessonItem]
    posture: list[PostureGroup]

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


def posture_label(sample: dict) -> str:
    if sample["source"] == "ball":
        return "Ball (right)"
    side = sample.get("side") or "right"
    if sample.get("keyKind") == "thumb":
        return f"{side.title()} thumb key {sample['angle']}°"
    return f"{side.title()} finger keys"


def median_or_none(values: list[float]) -> float | None:
    return round(statistics.median(values), 1) if values else None


def is_side_view(sample: dict) -> bool:
    return sample.get("view", "side") == "side"


def ball_rest_heights(samples: list[dict]) -> dict[str, float]:
    by_session: dict[str, list[float]] = defaultdict(list)
    for sample in samples:
        if sample["source"] == "ball" and is_side_view(sample):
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


def summarize_posture_group(label: str, samples: list[dict], ball_heights: dict[str, float]) -> PostureGroup:
    side = [sample for sample in samples if is_side_view(sample)]
    top = [sample for sample in samples if not is_side_view(sample)]

    def joint(name: str) -> float | None:
        return median_or_none([sample["thumb"][name] for sample in side])

    def side_wrist(name: str) -> list[float]:
        return [sample["wrist"][name] for sample in side if sample.get("wrist")]

    heights = [height for sample in side if (height := tip_height_vs_ball(sample, ball_heights)) is not None]
    top_sideways = [sample["wristSideways"] for sample in top if sample.get("wristSideways") is not None]
    side_sideways = [abs(value) for value in side_wrist("deviation")]
    return PostureGroup(
        label=label,
        side_samples=len(side),
        top_samples=len(top),
        thumb_cmc=joint("cmc"),
        thumb_mcp=joint("mcp"),
        thumb_ip=joint("ip"),
        wrist_extension=median_or_none(side_wrist("extension")),
        tip_height_vs_ball=round(statistics.median(heights), 2) if heights else None,
        thumb_spread=median_or_none([sample["thumbSpread"] for sample in top if sample.get("thumbSpread") is not None]),
        wrist_sideways=median_or_none(top_sideways or side_sideways),
        wrist_sideways_from="iPad, rough" if top_sideways else "iPhone, rough" if side_sideways else None,
    )


def build_report(trials: list[dict]) -> Report:
    return Report(
        sessions=len({trial["session"] for trial in trials}),
        thumb_positions=rank_thumb_positions(trials),
        lesson_items=summarize_lesson_items(trials),
        posture=summarize_posture(trials),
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
    lines += ["", "Right hand from the camera (medians; one side camera, joint angles within about 5 to 10 degrees)"]
    for group in report.posture:
        lines.append(
            f"  {group.label:<22} thumb base/middle/tip {group.thumb_cmc}/{group.thumb_mcp}/{group.thumb_ip} deg"
            f"  spread {group.thumb_spread}  wrist up {group.wrist_extension} sideways {group.wrist_sideways}"
            f" ({group.wrist_sideways_from})  tip vs ball {group.tip_height_vs_ball} hand lengths"
            f"  ({group.side_samples} side, {group.top_samples} top samples)"
        )
    return "\n".join(lines)
