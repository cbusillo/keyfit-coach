from keyfit_coach.relay import RemoteRelay

JPEG = "data:image/jpeg;base64,AAAA"


def upload(relay: RemoteRelay, code: str, **body: object) -> dict | None:
    return relay.accept({"code": code, "view": "front", "frames": [], **body})


def test_uploads_from_a_device_without_the_pairing_code_are_refused():
    relay = RemoteRelay()
    code = relay.start()
    wrong = "x" if code != "x" else "y"

    assert upload(relay, wrong, frames=[{"t": 1.0, "posture": {}}]) is None
    assert relay.frames_since(0) == []


def test_frames_are_handed_on_only_once_they_are_newer_than_the_last_read():
    relay = RemoteRelay()
    code = relay.start()
    upload(relay, code, frames=[{"t": 10.0, "posture": {"thumbSpread": 30}}, {"t": 20.0, "posture": {"thumbSpread": 31}}])

    assert [frame["t"] for frame in relay.frames_since(10.0)] == [20.0]


def test_stopping_the_session_closes_the_door_and_drops_the_preview():
    relay = RemoteRelay()
    code = relay.start()
    upload(relay, code, preview=JPEG)
    relay.stop()

    assert upload(relay, code) is None
    assert relay.snapshot()["preview"] is None


def test_only_a_small_jpeg_preview_is_kept():
    relay = RemoteRelay()
    code = relay.start()
    upload(relay, code, preview=JPEG + "first")
    upload(relay, code, preview="data:image/png;base64,AAAA")
    upload(relay, code, preview=JPEG + "A" * 100_000)

    assert (relay.snapshot()["preview"] or {}).get("image") == JPEG + "first"


def test_the_mac_choice_of_camera_reaches_the_ipad_in_its_next_reply():
    relay = RemoteRelay()
    code = relay.start()
    upload(relay, code, device={"running": True, "current": "b", "cameras": [{"deviceId": "u", "label": "Back Ultra Wide Camera"}]})
    relay.want(camera="u", running=True)

    assert upload(relay, code) == {"camera": "u", "running": True, "watching": None}
    assert relay.snapshot()["device"]["cameras"][0]["label"] == "Back Ultra Wide Camera"


def test_a_stop_pressed_on_the_ipad_is_not_undone_by_an_older_mac_wish():
    relay = RemoteRelay()
    code = relay.start()
    relay.want(running=True)

    assert upload(relay, code, localChange={"running": False}) == {"camera": None, "running": False, "watching": None}


def test_a_resumed_session_keeps_its_code_so_the_ipad_reconnects_by_itself():
    relay = RemoteRelay()
    code = relay.start()
    restarted = RemoteRelay()
    restarted.resume(code)

    assert upload(restarted, code) is not None


def test_the_mac_tells_the_ipad_which_hand_it_watches():
    relay = RemoteRelay()
    code = relay.start()
    relay.want(watching="left")
    relay.want(watching="nonsense")

    assert (upload(relay, code) or {}).get("watching") == "left"
