import json
import socket
import threading
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

import pytest

from keyfit_coach import server as server_module
from keyfit_coach.server import LanAccess, LanHandler, LocalHandler, start_lan_server


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args: object, **kwargs: object) -> None:
        return None


OPENER = urllib.request.build_opener(NoRedirect)


def free_port() -> int:
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


@pytest.fixture(autouse=True)
def data_folder(tmp_path, monkeypatch):
    monkeypatch.setenv("KEYFIT_COACH_DATA", str(tmp_path))
    monkeypatch.setattr(server_module.Settings, "pairing", None)
    return tmp_path


def serve(handler: type) -> tuple[ThreadingHTTPServer, str]:
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    return httpd, f"http://127.0.0.1:{httpd.server_address[1]}"


@pytest.fixture
def coach_url():
    httpd, url = serve(LocalHandler)
    yield url
    httpd.shutdown()


@pytest.fixture
def lan_url():
    httpd, url = serve(LanHandler)
    yield url
    httpd.shutdown()


def request(url: str, payload: object = None, cookie: str | None = None) -> tuple[int, dict, dict]:
    data = None if payload is None else json.dumps(payload).encode()
    headers = {"Content-Type": "application/json", **({"Cookie": cookie} if cookie else {})}
    try:
        with OPENER.open(urllib.request.Request(url, data=data, headers=headers)) as response:
            body = response.read()
            return response.status, dict(response.headers), json.loads(body) if body.startswith(b"{") else {}
    except urllib.error.HTTPError as error:
        body = error.read()
        return error.code, dict(error.headers), json.loads(body) if body.startswith(b"{") else {}


def pair(coach_url: str, lan_url: str) -> str:
    code = request(f"{coach_url}/api/pairing")[2]["code"]
    status, headers, _ = request(f"{lan_url}/api/pair", {"code": code, "name": "iPad"})
    assert status == 200
    return headers["Set-Cookie"].split(";")[0]


def test_a_saved_thumb_trial_shows_up_in_the_report(coach_url):
    trial = {"kind": "thumb", "session": "s1", "side": "left", "angle": 210, "ms": 640, "misses": []}

    assert request(f"{coach_url}/api/trials", trial)[0] == 200
    assert request(f"{coach_url}/api/report")[2]["thumb_positions"][0]["angle"] == 210


def test_a_trial_without_a_session_is_refused(coach_url):
    assert request(f"{coach_url}/api/trials", {"kind": "thumb"})[0] == 400


def test_the_approved_layout_survives_until_it_is_replaced(coach_url):
    layout = {"layers": [{"name": "BASE", "grid": [["KC_A", "KC_LSFT"]]}]}

    assert request(f"{coach_url}/api/layout", layout)[0] == 200
    assert request(f"{coach_url}/api/layout")[2]["layout"] == layout


def test_a_layout_with_a_non_text_key_is_refused(coach_url):
    assert request(f"{coach_url}/api/layout", {"layers": [{"name": "BASE", "grid": [[4]]}]})[0] == 400


def test_an_applied_proposal_is_no_longer_offered(coach_url, data_folder):
    (data_folder / "proposal.json").write_text(json.dumps({"title": "Shift to the outer column", "changes": []}))

    assert request(f"{coach_url}/api/proposal/applied", {})[0] == 200
    assert request(f"{coach_url}/api/proposal")[2]["proposal"] is None


def test_an_unpaired_device_on_the_network_sees_only_the_pairing_page(lan_url):
    status, headers, _ = request(f"{lan_url}/")
    assert (status, headers["Location"]) == (302, "/pair?next=/")
    assert request(f"{lan_url}/api/report")[0] == 401
    assert request(f"{lan_url}/api/trials", {"kind": "thumb", "session": "x"})[0] == 401
    assert request(f"{lan_url}/web/pair.html")[0] == 200


def test_a_wrong_pairing_code_is_refused(lan_url):
    assert request(f"{lan_url}/api/pair", {"code": "nope", "name": "guess"})[0] == 403


def test_a_paired_device_gets_the_whole_coach_until_it_is_unpaired(coach_url, lan_url):
    cookie = pair(coach_url, lan_url)

    assert request(f"{lan_url}/api/report", cookie=cookie)[0] == 200
    assert request(f"{lan_url}/ipad", cookie=cookie)[1]["Location"] == "/web/remote.html"

    [device] = request(f"{coach_url}/api/pairing")[2]["devices"]
    request(f"{coach_url}/api/unpair", {"deviceId": device["device_id"]})
    assert request(f"{lan_url}/api/report", cookie=cookie)[0] == 401


def test_the_ipad_learns_the_macs_camera_choice_from_its_next_upload(coach_url, lan_url):
    cookie = pair(coach_url, lan_url)
    request(f"{coach_url}/api/remote/control", {"camera": "ultra", "running": True})

    reply = request(f"{lan_url}/api/remote/frames", {"view": "front", "frames": []}, cookie=cookie)[2]

    assert reply["wanted"] == {"camera": "ultra", "running": True, "watching": None}


def test_the_network_listener_refuses_clients_that_are_not_the_proxy():
    access = LanAccess("https://keyfit.example.com", "127.0.0.1", free_port(), frozenset({"192.0.2.10"}))
    httpd = start_lan_server(access)

    with pytest.raises((urllib.error.URLError, ConnectionError)):
        urllib.request.urlopen(f"http://127.0.0.1:{access.listen_port}/pair", timeout=2)  # noqa: S310
    httpd.shutdown()


def test_after_pairing_the_ipad_lands_back_on_its_own_page(lan_url):
    status, headers, _ = request(f"{lan_url}/pair?next=/ipad")

    assert (status, headers["Location"]) == (302, "/web/pair.html?next=/ipad")
