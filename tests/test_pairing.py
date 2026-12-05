import pytest

from keyfit_coach import pairing as pairing_module
from keyfit_coach.pairing import MAX_FAILED_ATTEMPTS, Pairing


@pytest.fixture
def pairing(tmp_path):
    return Pairing(tmp_path / "paired-devices.json")


def test_a_device_that_enters_the_code_stays_paired_across_a_restart(pairing, tmp_path):
    token = pairing.pair(pairing.current_code(), "iPad")

    assert Pairing(tmp_path / "paired-devices.json").is_paired(token)


def test_a_code_works_once(pairing):
    code = pairing.current_code()
    pairing.pair(code, "iPad")

    assert pairing.pair(code, "second device") is None


def test_guessing_is_locked_out_after_a_few_wrong_codes(pairing):
    code = pairing.current_code()
    for _ in range(MAX_FAILED_ATTEMPTS):
        pairing.pair("not it", "guess")

    assert pairing.pair(code, "iPad") is None


def test_an_expired_code_is_refused(pairing, monkeypatch):
    code = pairing.current_code()
    later = pairing_module.time.monotonic() + pairing_module.CODE_LIFETIME_SECONDS + 1
    monkeypatch.setattr(pairing_module.time, "monotonic", lambda: later)

    assert pairing.pair(code, "iPad") is None


def test_unpairing_from_the_mac_ends_the_device_access(pairing):
    token = pairing.pair(pairing.current_code(), "iPad")
    [device] = pairing.devices()

    assert pairing.unpair(device.device_id)
    assert not pairing.is_paired(token)


def test_an_empty_or_missing_token_is_never_paired(pairing):
    assert not pairing.is_paired(None)
    assert not pairing.is_paired("")


def test_a_request_nobody_answers_is_forgotten(pairing, monkeypatch):
    asked = pairing.ask("iPad")
    assert asked is not None
    secret = asked[0]
    later = pairing_module.time.monotonic() + pairing_module.REQUEST_LIFETIME_SECONDS + 1
    monkeypatch.setattr(pairing_module.time, "monotonic", lambda: later)

    assert pairing.waiting_requests() == []
    assert pairing.answer(secret).state == "unknown"


def test_a_crowd_of_strangers_cannot_fill_the_macs_screen(pairing):
    for _ in range(pairing_module.MAX_WAITING_REQUESTS):
        pairing.ask("stranger")

    assert pairing.ask("one more") is None
