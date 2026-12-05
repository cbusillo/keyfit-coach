from keyfit_coach.relay import RemoteRelay

JPEG = "data:image/jpeg;base64,AAAA"


def upload(relay: RemoteRelay, **body: object) -> dict:
    return relay.accept({"view": "front", "frames": [], **body})


def test_frames_are_handed_on_only_once_they_are_newer_than_the_last_read():
    relay = RemoteRelay()
    upload(relay, frames=[{"t": 10.0, "posture": {"spread": 30}}, {"t": 20.0, "posture": {"spread": 31}}])

    assert [frame["t"] for frame in relay.frames_since(10.0)] == [20.0]


def test_only_a_small_jpeg_preview_is_kept():
    relay = RemoteRelay()
    upload(relay, preview=JPEG + "first", device={"running": True})
    upload(relay, preview="data:image/png;base64,AAAA")
    upload(relay, preview=JPEG + "A" * 100_000)

    assert (relay.snapshot()["preview"] or {}).get("image") == JPEG + "first"


def test_the_mac_choice_of_camera_and_hand_reaches_the_ipad_in_its_next_reply():
    relay = RemoteRelay()
    upload(relay, device={"running": True, "current": "b", "cameras": [{"deviceId": "u", "label": "Back Ultra Wide Camera"}]})
    relay.want(camera="u", running=True, watching="left")
    relay.want(watching="nonsense")

    assert upload(relay) == {"camera": "u", "running": True, "watching": "left"}
    assert relay.snapshot()["device"]["cameras"][0]["label"] == "Back Ultra Wide Camera"


def test_a_stop_pressed_on_the_ipad_is_not_undone_by_an_older_mac_wish():
    relay = RemoteRelay()
    relay.want(running=True)

    assert upload(relay, localChange={"running": False})["running"] is False


def test_an_ipad_that_stopped_sending_shows_as_not_connected(monkeypatch):
    relay = RemoteRelay()
    upload(relay, device={"running": True})
    assert relay.snapshot()["connected"]

    from keyfit_coach import relay as relay_module

    later = relay_module.server_time_ms() + relay_module.DEVICE_FRESH_MS + 1
    monkeypatch.setattr(relay_module, "server_time_ms", lambda: later)
    assert not relay.snapshot()["connected"]
