import json
import threading
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

import pytest

from keyfit_coach.server import RemoteHandler, TutorHandler


@pytest.fixture
def coach_url(tmp_path, monkeypatch):
    monkeypatch.setenv("KEYFIT_COACH_DATA", str(tmp_path))
    server = ThreadingHTTPServer(("127.0.0.1", 0), TutorHandler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    yield f"http://127.0.0.1:{server.server_address[1]}"
    server.shutdown()


def post_json(url: str, payload: object) -> int:
    request = urllib.request.Request(url, data=json.dumps(payload).encode(), headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request) as response:
            return response.status
    except urllib.error.HTTPError as error:
        return error.code


def get_status(url: str) -> int:
    try:
        with urllib.request.urlopen(url) as response:
            return response.status
    except urllib.error.HTTPError as error:
        return error.code


def test_a_saved_thumb_trial_shows_up_in_the_report(coach_url):
    trial = {"kind": "thumb", "session": "s1", "side": "left", "angle": 210, "ms": 640, "misses": []}

    assert post_json(f"{coach_url}/api/trials", trial) == 200
    with urllib.request.urlopen(f"{coach_url}/api/report") as response:
        report = json.load(response)

    assert report["thumb_positions"][0]["angle"] == 210


def test_a_trial_without_a_session_is_refused(coach_url):
    assert post_json(f"{coach_url}/api/trials", {"kind": "thumb"}) == 400


def test_the_page_and_firmware_keymap_are_served_but_other_repo_files_are_not(coach_url):
    assert get_status(f"{coach_url}/web/index.html") == 200
    assert get_status(f"{coach_url}/firmware/thumbfit/keymaps/thumbfit/keymap.c") == 200
    assert get_status(f"{coach_url}/pyproject.toml") == 404


def get_json(url: str) -> dict:
    with urllib.request.urlopen(url) as response:
        return json.load(response)


def test_the_approved_layout_survives_until_it_is_replaced(coach_url):
    layout = {"layers": [{"name": "BASE", "grid": [["KC_A", "KC_LSFT"]]}]}

    assert post_json(f"{coach_url}/api/layout", layout) == 200

    assert get_json(f"{coach_url}/api/layout")["layout"] == layout


def test_a_layout_with_a_non_text_key_is_refused(coach_url):
    assert post_json(f"{coach_url}/api/layout", {"layers": [{"name": "BASE", "grid": [[4]]}]}) == 400


def test_an_applied_proposal_is_no_longer_offered(coach_url, tmp_path):
    (tmp_path / "proposal.json").write_text(json.dumps({"title": "Shift to the outer column", "changes": []}))
    assert get_json(f"{coach_url}/api/proposal")["proposal"]["title"] == "Shift to the outer column"

    assert post_json(f"{coach_url}/api/proposal/applied", {}) == 200

    assert get_json(f"{coach_url}/api/proposal")["proposal"] is None


@pytest.fixture
def ipad_url(tmp_path, monkeypatch):
    monkeypatch.setenv("KEYFIT_COACH_DATA", str(tmp_path))
    server = ThreadingHTTPServer(("127.0.0.1", 0), RemoteHandler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    yield f"http://127.0.0.1:{server.server_address[1]}"
    server.shutdown()


def test_the_ipad_side_serves_only_its_own_page_and_never_results(ipad_url):
    assert get_status(f"{ipad_url}/web/remote.html") == 200
    assert get_status(f"{ipad_url}/api/report") == 404
    assert get_status(f"{ipad_url}/web/index.html") == 404
    assert get_status(f"{ipad_url}/firmware/thumbfit/keymaps/thumbfit/keymap.c") == 404


def test_ipad_frames_reach_the_mac_page_only_with_the_session_code(coach_url, ipad_url):
    session = post_json_reply(f"{coach_url}/api/remote/start", {})
    frame = {"t": 100.0, "posture": {"thumbSpread": 30.0}}

    assert post_json(f"{ipad_url}/api/remote/frames", {"code": "nope", "view": "front", "frames": [frame]}) == 403
    assert post_json(f"{ipad_url}/api/remote/frames", {"code": session["code"], "view": "front", "frames": [frame]}) == 200

    assert get_json(f"{coach_url}/api/remote/frames?since=0")["frames"][0]["posture"] == {"thumbSpread": 30.0}
    post_json(f"{coach_url}/api/remote/stop", {})


def test_without_the_ipad_option_a_session_explains_how_to_turn_it_on(coach_url):
    session = post_json_reply(f"{coach_url}/api/remote/start", {})

    assert session["url"] is None
    assert "--ipad" in session["problem"]
    post_json(f"{coach_url}/api/remote/stop", {})


def post_json_reply(url: str, payload: object) -> dict:
    request = urllib.request.Request(url, data=json.dumps(payload).encode(), headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(request) as response:
        return json.load(response)
