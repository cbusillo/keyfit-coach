from keyfit_coach.baseline import baseline_keys, baseline_runs


def press(expected: str, ms: int | None, correct: bool = True) -> dict:
    return {"kind": "baseKey", "keyboard": "MX Mechanical", "session": "s", "expected": expected, "ms": ms, "correct": correct}


def test_a_key_is_judged_by_its_clean_presses_and_counts_every_mistake():
    trials = [press("e", 120), press("e", 140), press("e", None, correct=False), press("e", 160), press("q", 400)]

    [slowest, e] = baseline_keys(trials)

    assert (slowest.character, slowest.median_ms) == ("q", 400)
    assert (e.median_ms, e.presses, e.error_rate) == (140, 4, 0.25)


def test_each_finished_passage_is_one_normal_speed_point():
    trials = [
        {
            "kind": "baseline",
            "session": "s",
            "at": "2026-12-05T19:00:00Z",
            "keyboard": "MX Mechanical",
            "wordsPerMinute": 62.5,
            "accuracy": 0.97,
        }
    ]

    assert [(run.keyboard, run.words_per_minute, run.accuracy) for run in baseline_runs(trials)] == [("MX Mechanical", 62.5, 0.97)]
