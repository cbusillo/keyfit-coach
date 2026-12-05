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


def test_a_busy_page_stays_busy_only_while_it_keeps_saying_so(tmp_path):
    live = LiveState(tmp_path)
    live.report_page_state(busy=True, testing=True)
    assert live.page_is_busy() and live.page_is_testing()

    live.report_page_state(busy=False)
    assert not live.page_is_busy() and not live.page_is_testing()
