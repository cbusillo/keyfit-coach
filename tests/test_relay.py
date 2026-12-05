from keyfit_coach.relay import RemoteRelay


def test_frames_from_a_device_without_the_pairing_code_are_refused():
    relay = RemoteRelay()
    code = relay.start()
    wrong = "x" if code != "x" else "y"

    assert relay.accept(wrong, "front", [{"t": 1.0, "posture": {}}]) is False
    assert relay.frames_since(0) == []


def test_frames_are_handed_on_only_once_they_are_newer_than_the_last_read():
    relay = RemoteRelay()
    code = relay.start()
    relay.accept(code, "front", [{"t": 10.0, "posture": {"thumbSpread": 30}}, {"t": 20.0, "posture": {"thumbSpread": 31}}])

    assert [frame["t"] for frame in relay.frames_since(10.0)] == [20.0]


def test_stopping_the_session_closes_the_door():
    relay = RemoteRelay()
    code = relay.start()
    relay.stop()

    assert relay.accept(code, "front", [{"t": 1.0}]) is False
