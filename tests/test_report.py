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


def posture(source: str, tip_y: float, cmc: float, wrist_up: float | None = 20.0, **key: object) -> dict:
    sample = {"kind": "posture", "view": "front", "session": "s1", "source": source, "tip": [0.5, tip_y], "handLength": 0.2}
    return {**sample, "thumb": {"cmc": cmc, "mcp": 10.0, "ip": 5.0}, "wristUp": wrist_up, **key}


def test_a_thumb_key_reached_by_dropping_the_thumb_shows_below_the_ball():
    trials = [
        posture("ball", 0.50, 10.0),
        posture("ball", 0.52, 12.0),
        posture("key", 0.61, 30.0, keyKind="thumb", angle=110),
    ]

    groups = {group.label: group for group in build_report(trials).posture}

    assert groups["Right thumb key 110°"].tip_height_vs_ball == -0.5
    assert groups["Right thumb key 110°"].thumb_cmc == 30.0
    assert groups["Ball (right)"].front_samples == 2


def test_wrist_angles_ignore_frames_where_the_elbow_was_out_of_view():
    trials = [posture("key", 0.5, 10.0, keyKind="finger"), posture("key", 0.5, 10.0, wrist_up=None, keyKind="finger")]

    group = build_report(trials).posture[0]

    assert group.wrist_up == 20.0
    assert group.tip_height_vs_ball is None


def test_spread_and_sideways_bend_come_from_the_iphone_above_when_it_saw_the_press():
    front = posture("key", 0.5, 10.0, keyKind="finger", spread=25.0, wristSideways=30.0)
    above = {
        "kind": "posture",
        "view": "top",
        "session": "s1",
        "source": "key",
        "keyKind": "finger",
        "thumb": {"cmc": 14.0, "mcp": 10.0, "ip": 5.0},
        "spread": 40.0,
        "wristSideways": 12.0,
    }

    group = build_report([front, above]).posture[0]

    assert (group.thumb_spread, group.wrist_sideways, group.wrist_sideways_from) == (40.0, 12.0, "iPhone, from above")
    assert (group.front_samples, group.top_samples, group.thumb_cmc) == (1, 1, 12.0)


def test_the_thumb_height_comes_only_from_the_ipad_since_from_above_height_cannot_be_seen():
    trials = [posture("ball", 0.5, 10.0), {**posture("key", 0.9, 10.0, keyKind="thumb", angle=10), "view": "top"}]

    groups = {group.label: group for group in build_report(trials).posture}

    assert groups["Right thumb key 10°"].tip_height_vs_ball is None


def test_left_hand_keys_get_their_own_rows_without_a_ball_height():
    trials = [posture("ball", 0.5, 10.0), posture("key", 0.7, 25.0, keyKind="thumb", angle=10, side="left")]

    groups = {group.label: group for group in build_report(trials).posture}

    assert groups["Left thumb key 10°"].thumb_cmc == 25.0
    assert groups["Left thumb key 10°"].tip_height_vs_ball is None
