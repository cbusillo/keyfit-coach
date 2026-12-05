import os
import time

from keyfit_coach.live import WATCHED_PAGE_DIRECTORIES, WATCHED_PAGE_SUFFIXES, LiveState, files_fingerprint


def test_the_page_version_changes_when_a_watched_file_changes(tmp_path):
    page = tmp_path / "web" / "app.css"
    page.parent.mkdir()
    page.write_text("body {}")
    before = files_fingerprint(tmp_path, WATCHED_PAGE_DIRECTORIES, WATCHED_PAGE_SUFFIXES)

    os.utime(page, ns=(time.time_ns(), time.time_ns() + 1_000_000_000))

    assert files_fingerprint(tmp_path, WATCHED_PAGE_DIRECTORIES, WATCHED_PAGE_SUFFIXES) != before


def test_files_outside_the_watched_kinds_do_not_reload_the_page(tmp_path):
    (tmp_path / "web").mkdir()
    before = files_fingerprint(tmp_path, WATCHED_PAGE_DIRECTORIES, WATCHED_PAGE_SUFFIXES)

    (tmp_path / "web" / "notes.md").write_text("draft")

    assert files_fingerprint(tmp_path, WATCHED_PAGE_DIRECTORIES, WATCHED_PAGE_SUFFIXES) == before


def test_one_page_finishing_its_test_does_not_clear_another_pages_test(tmp_path):
    live = LiveState(tmp_path)
    live.report_page_state("mac", testing=True)
    live.report_page_state("second tab", testing=True)

    live.report_page_state("second tab", testing=False)
    assert live.page_is_testing()

    live.report_page_state("mac", testing=False)
    assert not live.page_is_testing()


def test_a_page_that_stops_reporting_stops_counting(tmp_path, monkeypatch):
    live = LiveState(tmp_path)
    live.report_page_state("closed tab", testing=True)
    later = time.monotonic() + 60
    monkeypatch.setattr(time, "monotonic", lambda: later)

    assert not live.page_is_testing()
