import json
import threading
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

import pytest

from keyfit_coach.server import TutorHandler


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
