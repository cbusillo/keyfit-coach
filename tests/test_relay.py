from keyfit_coach import relay as relay_module
from keyfit_coach.relay import RemoteRelay

JPEG = "data:image/jpeg;base64,AAAA"
IPHONE = "iphone-0001"
IPAD = "ipad-00000001"


def upload(relay: RemoteRelay, device_id: str = IPAD, name: str = "iPad", **body: object) -> dict | None:
    return relay.accept({"deviceId": device_id, "name": name, "view": "front", "frames": [], **body})


def shown(relay: RemoteRelay) -> dict[str, dict]:
    return {device["deviceId"]: device for device in relay.snapshot()["devices"]}


def test_frames_are_handed_on_only_once_they_are_newer_than_the_last_read():
    relay = RemoteRelay()
    upload(relay, frames=[{"t": 10.0, "posture": {"spread": 30}}, {"t": 20.0, "posture": {"spread": 31}}])

    assert [frame["t"] for frame in relay.frames_since(10.0)] == [20.0]


def test_each_frame_keeps_the_view_its_device_measured_it_from():
    relay = RemoteRelay()
    upload(relay, IPHONE, "iPhone", view="top", frames=[{"t": 1.0}])
    upload(relay, frames=[{"t": 2.0}])

    assert [(frame["deviceId"], frame["view"]) for frame in relay.frames_since(0)] == [(IPHONE, "top"), (IPAD, "front")]


def test_a_new_device_keeps_the_view_it_chose_until_the_mac_changes_it():
    relay = RemoteRelay()

    assert upload(relay, IPHONE, "iPhone", view="top") == {"view": "top"}
    assert upload(relay) == {"view": "front"}


def test_only_a_small_jpeg_preview_is_kept():
    relay = RemoteRelay()
    upload(relay, preview=JPEG + "first")
    upload(relay, preview="data:image/png;base64,AAAA")
    upload(relay, preview=JPEG + "A" * 100_000)

    assert shown(relay)[IPAD]["preview"]["image"] == JPEG + "first"


def test_the_macs_wishes_reach_only_the_device_they_were_for():
    relay = RemoteRelay()
    upload(relay, IPHONE, "iPhone", view="top")
    upload(relay, device={"running": True, "cameras": [{"deviceId": "u", "label": "Back Ultra Wide Camera"}]})
    relay.want(IPAD, {"camera": "u", "running": True, "watching": "left", "view": "top"})
    relay.want(IPAD, {"watching": "nonsense", "view": "sideways"})

    assert upload(relay) == {"view": "top", "camera": "u", "running": True, "watching": "left"}
    assert upload(relay, IPHONE, "iPhone", view="top") == {"view": "top"}
    assert shown(relay)[IPAD]["state"]["cameras"][0]["label"] == "Back Ultra Wide Camera"


def test_a_stop_pressed_on_the_device_is_not_undone_by_an_older_mac_wish():
    relay = RemoteRelay()
    upload(relay)
    relay.want(IPAD, {"running": True})

    assert upload(relay, localChange={"running": False}) == {"view": "front", "running": False}


def test_an_upload_without_a_device_id_is_ignored():
    relay = RemoteRelay()

    assert relay.accept({"view": "front", "frames": [{"t": 1.0}]}) is None
    assert relay.frames_since(0) == []


def test_a_device_that_stopped_sending_disappears_from_the_mac(monkeypatch):
    relay = RemoteRelay()
    upload(relay)
    assert IPAD in shown(relay)

    later = relay_module.server_time_ms() + relay_module.DEVICE_FRESH_MS + 1
    monkeypatch.setattr(relay_module, "server_time_ms", lambda: later)
    assert shown(relay) == {}


def test_each_frame_keeps_the_lens_and_zoom_it_was_measured_with():
    relay = RemoteRelay()
    upload(relay, frames=[{"t": 1.0}], setup={"lens": "Back Ultra Wide Camera", "zoom": 1.4})

    assert relay.frames_since(0)[0]["setup"] == {"lens": "Back Ultra Wide Camera", "zoom": 1.4}


def test_a_zoom_slider_is_offered_only_for_a_camera_that_reports_a_zoom_range():
    relay = RemoteRelay()
    upload(relay, device={"running": True, "zoom": {"min": 1, "max": 1}})
    assert shown(relay)[IPAD]["state"]["zoom"] is None

    upload(relay, device={"running": True, "zoom": {"min": 1, "max": 6, "step": 0.1, "value": 2}})
    assert shown(relay)[IPAD]["state"]["zoom"] == {"min": 1.0, "max": 6.0, "step": 0.1, "value": 2.0}


def test_choosing_another_lens_drops_the_zoom_set_for_the_last_one():
    relay = RemoteRelay()
    upload(relay)
    relay.want(IPAD, {"camera": "wide", "zoom": 2})
    relay.want(IPAD, {"camera": "ultra"})

    assert upload(relay) == {"view": "front", "camera": "ultra"}


def test_the_mac_hears_why_a_camera_that_is_open_sends_nothing_useful():
    relay = RemoteRelay()
    health = {"framesPerSecond": 30, "luma": 0.4, "firstLuma": 0.5, "problem": "black", "error": None, "delegate": "GPU"}
    upload(relay, device={"running": False, "cameraOpen": True, "health": health})

    state = shown(relay)[IPAD]["state"]
    assert (state["running"], state["cameraOpen"], state["health"]["problem"]) == (False, True, "black")


def test_a_name_given_on_the_mac_reaches_the_device():
    relay = RemoteRelay()
    upload(relay)
    relay.want(IPAD, {"name": "  iPad on the stand  "})
    relay.want(IPAD, {"name": "   "})

    assert upload(relay) == {"view": "front", "name": "iPad on the stand"}


def test_the_mac_sees_how_far_behind_each_camera_is(monkeypatch):
    relay = RemoteRelay()
    now = relay_module.server_time_ms()
    upload(relay, timing={"capturedAt": now - 120, "processedAt": now - 80, "sentAt": now - 40, "inferenceMs": 30})

    monkeypatch.setattr(relay_module, "server_time_ms", lambda: now + 1000)

    assert 1110 <= shown(relay)[IPAD]["lagMs"] <= 1130
