from __future__ import annotations

import itertools
import statistics
from collections import Counter, defaultdict
from collections.abc import Callable
from dataclasses import dataclass

ENOUGH_PRESSES = 12
MIN_TRUST_SAMPLES = 10


@dataclass(frozen=True)
class ThumbPosition:
    side: str
    angle: int
    presses: int
    enough: bool
    median_ms: float
    ms_low: float | None
    ms_high: float | None
    first_try_rate: float
    median_movement_ms: float | None


@dataclass(frozen=True)
class WrongKey:
    side: str
    aimed_angle: int
    hit: str
    count: int


@dataclass(frozen=True)
class TrustRow:
    view: str
    angle: str
    samples: int
    spread: float | None
    key_difference: float | None
    verdict: str


@dataclass(frozen=True)
class TapHoldKey:
    key: str
    uses: int
    holds: int
    likely_misfires: int


def thumb_test_trials(trials: list[dict]) -> list[dict]:
    return [trial for trial in trials if trial.get("kind") == "thumb" and trial.get("mode", "thumb") == "thumb"]


def middle_half(values: list[float]) -> tuple[float | None, float | None]:
    if len(values) < 2:
        return None, None
    low, _, high = statistics.quantiles(values, n=4)
    return round(low), round(high)


def summarize_thumb_position(side: str, angle: int, trials: list[dict]) -> ThumbPosition:
    times = [trial["ms"] for trial in trials]
    movements = [trial["movementMs"] for trial in trials if isinstance(trial.get("movementMs"), int | float)]
    low, high = middle_half(times)
    return ThumbPosition(
        side=side,
        angle=angle,
        presses=len(trials),
        enough=len(trials) >= ENOUGH_PRESSES,
        median_ms=round(statistics.median(times)),
        ms_low=low,
        ms_high=high,
        first_try_rate=round(sum(1 for trial in trials if not trial["misses"]) / len(trials), 3),
        median_movement_ms=round(statistics.median(movements)) if movements else None,
    )


def rank_thumb_positions(trials: list[dict]) -> list[ThumbPosition]:
    by_position: dict[tuple[str, int], list[dict]] = defaultdict(list)
    for trial in thumb_test_trials(trials):
        by_position[(trial["side"], trial["angle"])].append(trial)
    positions = [summarize_thumb_position(side, angle, group) for (side, angle), group in by_position.items()]
    return sorted(positions, key=lambda position: (position.side, not position.enough, position.median_ms))


def hit_name(miss: dict) -> str:
    if miss.get("angle") is not None:
        return f"{miss.get('side') or ''} thumb {miss['angle']}°".strip()
    return f"key {miss.get('row')},{miss.get('col')}"


def wrong_keys(trials: list[dict]) -> list[WrongKey]:
    counts: Counter[tuple[str, int, str]] = Counter()
    for trial in thumb_test_trials(trials):
        for miss in trial["misses"]:
            counts[(trial["side"], trial["angle"], hit_name(miss))] += 1
    return [WrongKey(side, angle, hit, count) for (side, angle, hit), count in counts.most_common()]


POSTURE_ANGLES: dict[str, Callable[[dict], object]] = {
    "thumb base bend": lambda sample: (sample.get("thumb") or {}).get("cmc"),
    "thumb middle bend": lambda sample: (sample.get("thumb") or {}).get("mcp"),
    "thumb tip bend": lambda sample: (sample.get("thumb") or {}).get("ip"),
    "thumb spread": lambda sample: sample.get("spread"),
    "wrist sideways": lambda sample: sample.get("wristSideways"),
    "wrist up": lambda sample: sample.get("wristUp"),
}


def angle_values(samples: list[dict], read: Callable[[dict], object]) -> list[float]:
    return [value for sample in samples if isinstance(value := read(sample), int | float)]


def typical_key_difference(samples: list[dict], read: Callable[[dict], object]) -> float | None:
    by_angle: dict[int, list[float]] = defaultdict(list)
    for sample in samples:
        value = read(sample)
        if sample.get("keyKind") == "thumb" and sample.get("side") == "right" and isinstance(value, int | float):
            by_angle[sample["angle"]].append(value)
    medians = [statistics.median(values) for values in by_angle.values() if values]
    differences = [abs(a - b) for a, b in itertools.combinations(medians, 2)]
    return round(statistics.median(differences), 1) if differences else None


def trust_verdict(spread: float | None, key_difference: float | None) -> str:
    if spread is None:
        return "not enough presses yet"
    if key_difference is None:
        return "run the thumb test to compare"
    return "steady enough to rank keys" if spread < key_difference else "too noisy to rank keys"


def trust_check(trials: list[dict]) -> list[TrustRow]:
    posture = [trial for trial in trials if trial.get("kind") == "posture" and trial.get("source") == "key"]
    rows = []
    for view in sorted({sample.get("view", "side") for sample in posture}):
        in_view = [sample for sample in posture if sample.get("view", "side") == view]
        checked = [sample for sample in in_view if sample.get("activity") == "trust"]
        compared = [sample for sample in in_view if sample.get("activity") == "thumb"]
        for name, read in POSTURE_ANGLES.items():
            values = angle_values(checked, read)
            if not values:
                continue
            spread = round(statistics.stdev(values), 1) if len(values) >= MIN_TRUST_SAMPLES else None
            difference = typical_key_difference(compared, read)
            rows.append(TrustRow(view, name, len(values), spread, difference, trust_verdict(spread, difference)))
    return rows


def tap_hold_keys(trials: list[dict]) -> list[TapHoldKey]:
    totals: dict[str, Counter[str]] = defaultdict(Counter)
    for trial in trials:
        if trial.get("kind") == "tapHold":
            totals[trial["key"]].update({name: int(trial.get(name, 0)) for name in ("uses", "holds", "likelyMisfires")})
    return [TapHoldKey(key, counts["uses"], counts["holds"], counts["likelyMisfires"]) for key, counts in sorted(totals.items())]
