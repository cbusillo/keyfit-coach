from keyfit_coach.report import build_report


def thumb_trial(angle: int, ms: int, misses: int = 0, side: str = "right") -> dict:
    return {"kind": "thumb", "session": "s1", "side": side, "angle": angle, "ms": ms, "misses": [{"row": 13, "col": 0}] * misses}


def test_a_fast_key_that_is_often_missed_ranks_below_a_slower_reliable_key():
    trials = [thumb_trial(10, 400, misses=1), thumb_trial(10, 400), thumb_trial(110, 550), thumb_trial(110, 560)]

    ranked = [position.angle for position in build_report(trials).thumb_positions]

    assert ranked == [110, 10]


def test_thumb_positions_rank_within_each_half():
    trials = [thumb_trial(10, 900, side="left"), thumb_trial(110, 300, side="left"), thumb_trial(10, 500)]

    ranked = [(position.side, position.angle) for position in build_report(trials).thumb_positions]

    assert ranked == [("left", 110), ("left", 10), ("right", 10)]


def test_lesson_item_speed_reflects_recent_attempts_not_the_first_slow_ones():
    slow_start = [{"kind": "lesson", "session": "s1", "item": "space", "ms": 3000, "errors": 0}] * 10
    now_fast = [{"kind": "lesson", "session": "s2", "item": "space", "ms": 400, "errors": 0}] * 10

    report = build_report(slow_start + now_fast)

    assert report.lesson_items[0].recent_median_ms == 400
    assert report.sessions == 2
