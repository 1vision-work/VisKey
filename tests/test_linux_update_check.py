#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
"""Tests for the automatic update check logic of the Linux settings app (stdlib only, no GTK).

Run: python3 tests/test_linux_update_check.py
"""
import contextlib
import json
import os
import sys
import tempfile
import time
import unittest

PROJECT_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, os.path.join(PROJECT_ROOT, "linux", "ibus"))

import viskey_settings_model as model  # noqa: E402

try:
    import tkinter  # noqa: F401
    _HAVE_TK = True
except ImportError:
    _HAVE_TK = False

DAY = 24 * 3600
NOW = 1_800_000_000


# Version precedence (SemVer 2.0). Same tables as tests/test_update_policy.cpp (macOS) and
# windows/tests/test_update_policy.cpp: keep the three in sync.
COMPARE_CASES = [
    ("1.1.0-beta.5", "1.1.0-beta.6", -1),
    ("1.1.0-beta.6", "1.1.0-rc.1", -1),
    ("1.1.0-rc.1", "1.1.0", -1),
    ("1.1.0", "1.1.1", -1),
    ("1.1.0-beta.9", "1.1.0-beta.10", -1),
    ("1.1.0-alpha", "1.1.0-alpha.1", -1),
    ("1.1.0-alpha.1", "1.1.0-alpha.beta", -1),
    ("1.1.0-alpha.beta", "1.1.0-beta", -1),
    ("1.1.0-beta", "1.1.0-beta.2", -1),
    ("1.1.0-RC.1", "1.1.0-rc.1", -1),
    ("1.0.0-beta.99999999999999999998", "1.0.0-beta.99999999999999999999", -1),
    ("1.9.9", "1.10.0", -1),
    ("1.99.99", "2.0.0", -1),
    ("0.9.9", "1.0.0-rc.1", -1),
    ("v1.1.0-beta.6", "1.1.0-beta.6", 0),
    ("V1.1.0", "1.1.0", 0),
    ("1.1.0+build.5", "1.1.0+build.9", 0),
    ("1.1.0-beta.6+exp.sha.5114f85", "1.1.0-beta.6", 0),
    ("1.0", "1.0.0", 0),
    ("1.0.0-beta.01", "1.0.0-beta.1", 0),
]

PARSE_CASES = [  # (text, canonical form or None when it is not a version)
    ("v1.2.3", "1.2.3"),
    ("1.2", "1.2.0"),
    ("V2", "2.0.0"),
    (" 1.1.0-beta.5 ", "1.1.0-beta.5"),
    ("1.1.0-rc.1+build.7", "1.1.0-rc.1"),
    ("1.1.0+b", "1.1.0"),
    ("v1.2.0-rc1", "1.2.0-rc1"),
    ("", None),
    ("v", None),
    ("nightly", None),
    ("latest", None),
    ("1.2.3.4", None),
    ("1.x", None),
    ("1.0-", None),
    ("1.0.0-beta..1", None),
    ("1.0.0+", None),
]

PICK_CASES = [  # (non-draft tags in API order, expected tag or None)
    (["v1.1.0-beta.5", "v1.1.0-beta.6"], "v1.1.0-beta.6"),   # API order is not trusted
    (["v1.1.0-beta.10", "v1.1.0-beta.9"], "v1.1.0-beta.10"),
    (["v1.1.0-rc.1", "v1.1.0", "v1.1.0-beta.6"], "v1.1.0"),
    (["nightly", "v1.0.0"], "v1.0.0"),
    (["nightly"], None),
    ([], None),
]


class VersionPrecedenceTests(unittest.TestCase):
    def test_compare_table(self):
        for a, b, expected in COMPARE_CASES:
            with self.subTest(a=a, b=b):
                self.assertEqual(model.compare_versions(a, b), expected)
                self.assertEqual(model.compare_versions(b, a), -expected)

    def test_parse_table(self):
        for text, canonical in PARSE_CASES:
            with self.subTest(text=text):
                self.assertEqual(model.format_version(text), canonical)
                self.assertEqual(model.parse_semver(text) is None, canonical is None)

    def test_pick_table(self):
        for tags, expected in PICK_CASES:
            with self.subTest(tags=tags):
                releases = [{"tag_name": t, "html_url": "https://example.invalid/" + t} for t in tags]
                result = model.evaluate_releases("0.0.1", releases)
                if expected is None:
                    self.assertEqual(result.status, "error")
                else:
                    self.assertEqual(result.status, "newer")
                    self.assertEqual(result.url, "https://example.invalid/" + expected)
                    self.assertEqual(result.version, model.format_version(expected))

    def test_beta_user_hears_about_the_next_beta(self):
        releases = [{"tag_name": "v1.1.0-beta.5"}, {"tag_name": "v1.1.0-beta.6+build.3"},
                    {"tag_name": "v9.0.0", "draft": True}]
        result = model.evaluate_releases("1.1.0-beta.5", releases)
        self.assertEqual((result.status, result.version), ("newer", "1.1.0-beta.6"))
        self.assertEqual(model.evaluate_releases("1.1.0-beta.6", releases).status, "latest")
        self.assertEqual(model.evaluate_releases("1.1.0", releases).status, "latest")
        state = model.record_update_result(model.default_update_state(), result)
        state["last_notified_version"] = "1.1.0-beta.5"
        self.assertEqual(model.version_to_notify(state, "1.1.0-beta.5"), "1.1.0-beta.6")
        state["last_notified_version"] = "1.1.0-beta.6"
        self.assertIsNone(model.version_to_notify(state, "1.1.0-beta.5"))

    def test_parse_trims_only_ascii_blanks_like_the_cpp_parsers(self):
        # macOS/Windows trim " \t\r\n" only; \f, \v and non-ASCII digits are not versions.
        self.assertEqual(model.format_version("\t1.2.3\r\n"), "1.2.3")
        for text in ("1.2.3\f", "\v1.2.3", "1.2.3\x1c", "1.2.3\u00a0", "\u0661.2.3"):
            with self.subTest(text=text):
                self.assertIsNone(model.parse_semver(text))

    def test_parse_version_keeps_the_numeric_core(self):
        self.assertEqual(model.parse_version("v1.1.0-beta.6+b"), (1, 1, 0))


class SettingTests(unittest.TestCase):
    def test_auto_check_defaults_on_and_is_a_bool_setting(self):
        self.assertIs(model.default_config()["auto_check_updates"], True)
        self.assertIs(model.merge_config({"auto_check_updates": False})["auto_check_updates"], False)
        self.assertIs(model.merge_config({"auto_check_updates": "no"})["auto_check_updates"], True)

    def test_interval_is_24h_and_tick_is_shorter(self):
        self.assertEqual(model.AUTO_CHECK_INTERVAL, DAY)
        self.assertLess(model.AUTO_CHECK_TICK, model.AUTO_CHECK_INTERVAL)


class ThrottleTests(unittest.TestCase):
    def test_disabled_never_due(self):
        self.assertFalse(model.auto_check_due(False, 0, NOW))
        self.assertFalse(model.auto_check_due(False, NOW - 10 * DAY, NOW))

    def test_first_run_is_due(self):
        self.assertTrue(model.auto_check_due(True, 0, NOW))
        self.assertTrue(model.auto_check_due(True, None, NOW))
        self.assertTrue(model.auto_check_due(True, "garbage", NOW))

    def test_at_most_once_per_24h(self):
        self.assertFalse(model.auto_check_due(True, NOW - 1, NOW))
        self.assertFalse(model.auto_check_due(True, NOW - DAY + 1, NOW))
        self.assertTrue(model.auto_check_due(True, NOW - DAY, NOW))
        self.assertTrue(model.auto_check_due(True, NOW - 3 * DAY, NOW))

    def test_clock_moved_back_does_not_block_forever(self):
        self.assertTrue(model.auto_check_due(True, NOW + 3600, NOW))

    def test_failed_attempt_also_throttles(self):
        def failing(_version):
            return model.UpdateResult("error", message="Không kết nối được tới GitHub")
        _result, state = model.run_update_check("1.0.0", model.default_update_state(), None,
                                                now=NOW, check=failing)
        self.assertEqual(state["last_attempt"], NOW)
        self.assertEqual(state["last_status"], "error")
        self.assertFalse(model.auto_check_due(True, state["last_attempt"], NOW + 3600))
        self.assertTrue(model.auto_check_due(True, state["last_attempt"], NOW + DAY))


class NotifyOnceTests(unittest.TestCase):
    def newer_state(self, version, notified=""):
        state = model.record_update_result(
            model.default_update_state(),
            model.UpdateResult("newer", version=version, url="https://example.invalid/r"))
        state["last_notified_version"] = notified
        return state

    def test_notifies_new_version_once(self):
        state = self.newer_state("1.1.0")
        self.assertEqual(model.version_to_notify(state, "1.0.0"), "1.1.0")
        state["last_notified_version"] = "1.1.0"
        self.assertIsNone(model.version_to_notify(state, "1.0.0"))

    def test_notifies_again_for_an_even_newer_version(self):
        self.assertEqual(model.version_to_notify(self.newer_state("1.2.0", "1.1.0"), "1.0.0"), "1.2.0")

    def test_nothing_to_notify(self):
        self.assertIsNone(model.version_to_notify(model.default_update_state(), "1.0.0"))
        # user already upgraded past the stored version
        self.assertIsNone(model.version_to_notify(self.newer_state("1.1.0"), "1.1.0"))
        self.assertIsNone(model.version_to_notify(self.newer_state("1.1.0"), "1.2.0"))
        # an older notified marker does not suppress, garbage marker is ignored
        self.assertEqual(model.version_to_notify(self.newer_state("1.1.0", "junk"), "1.0.0"), "1.1.0")

    def test_known_newer_version(self):
        self.assertEqual(model.known_newer_version(self.newer_state("1.1.0"), "1.0.0"),
                         ("1.1.0", "https://example.invalid/r"))
        self.assertIsNone(model.known_newer_version(self.newer_state("1.1.0"), "1.1.0"))

    def test_errors_keep_known_newer_version_latest_clears_it(self):
        state = self.newer_state("1.1.0", "1.1.0")
        err = model.record_update_result(state, model.UpdateResult("error", message="x"))
        self.assertEqual(err["latest_version"], "1.1.0")
        self.assertEqual(err["last_message"], "x")
        self.assertEqual(err["last_notified_version"], "1.1.0")
        latest = model.record_update_result(err, model.UpdateResult("latest", version="1.1.0"))
        self.assertEqual(latest["latest_version"], "")
        self.assertEqual(latest["last_message"], "")


class UnparsableCurrentVersionTests(unittest.TestCase):
    """A dev build ("1.0.0-dirty+local" is valid SemVer, but "1.0.0.dirty", "unknown" or "" are not)
    counts as older than any release, as on macOS and Windows; the check never raises."""

    RELEASES = [{"tag_name": "v1.1.0", "html_url": "https://example.invalid/r"}]
    BAD = ["", "unknown", "1.0.0.dirty", "dev-local", None]

    def test_is_newer_version(self):
        for current in self.BAD:
            self.assertTrue(model.is_newer_version("1.0.0", current), repr(current))
        self.assertFalse(model.is_newer_version("garbage", "1.0.0"))
        self.assertFalse(model.is_newer_version("garbage", "unknown"))
        self.assertTrue(model.is_newer_version("1.1.0", "1.0.0"))
        self.assertFalse(model.is_newer_version("1.0.0", "1.0.0"))

    def test_evaluate_releases_reports_newer(self):
        for current in self.BAD:
            r = model.evaluate_releases(current, self.RELEASES)
            self.assertEqual((r.status, r.version, r.url),
                             ("newer", "1.1.0", "https://example.invalid/r"), repr(current))
        # a valid pre-release/build-metadata dev string still compares normally
        self.assertEqual(model.evaluate_releases("1.1.0-dirty+local", self.RELEASES).status, "newer")
        self.assertEqual(model.evaluate_releases("1.1.0+local", self.RELEASES).status, "latest")

    def test_shared_check_and_ui_helpers_agree(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "update_state.json")
            result, state = model.run_update_check(
                "unknown", model.default_update_state(), state_path=path, now=NOW,
                check=lambda v: model.check_for_update(v, fetch=lambda _v: self.RELEASES))
        self.assertEqual(result.status, "newer")
        self.assertEqual(model.known_newer_version(state, "unknown"), ("1.1.0", "https://example.invalid/r"))
        self.assertEqual(model.version_to_notify(state, ""), "1.1.0")
        state["last_notified_version"] = "1.1.0"
        self.assertIsNone(model.version_to_notify(state, ""))
        self.assertIn("1.1.0", model.format_last_check(state, now=NOW))


class SharedCheckTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.path = os.path.join(self._tmp.name, "state", "update_check.json")

    def tearDown(self):
        self._tmp.cleanup()

    def test_run_update_check_uses_the_same_request_and_persists(self):
        calls = []

        def fake_fetch(version):
            calls.append(version)
            # The attempt is recorded before the request goes out.
            with open(self.path, encoding="utf-8") as f:
                self.assertEqual(json.load(f)["last_attempt"], NOW)
            return [{"tag_name": "v1.3.0", "html_url": "https://example.invalid/v1.3.0"},
                    {"tag_name": "v9.0.0", "draft": True}]

        def check(version):
            return model.check_for_update(version, fetch=fake_fetch)

        result, state = model.run_update_check("1.0.0", model.default_update_state(), self.path,
                                               now=NOW, check=check)
        self.assertEqual(calls, ["1.0.0"])
        self.assertEqual((result.status, result.version), ("newer", "1.3.0"))
        stored = model.load_update_state(self.path)
        self.assertEqual(stored, state)
        self.assertEqual(stored["latest_url"], "https://example.invalid/v1.3.0")
        self.assertEqual(set(stored), set(model.default_update_state()))

    def test_run_update_check_survives_unwritable_state(self):
        blocker = os.path.join(self._tmp.name, "file")
        open(blocker, "w").close()
        result, state = model.run_update_check(
            "1.0.0", model.default_update_state(), os.path.join(blocker, "x.json"), now=NOW,
            check=lambda v: model.UpdateResult("latest", version=v))
        self.assertEqual(result.status, "latest")
        self.assertEqual(state["last_attempt"], NOW)

    def test_in_memory_state_writes_nothing(self):
        model.save_update_state({"last_attempt": 1}, None)
        model.run_update_check("1.0.0", model.default_update_state(), None, now=NOW,
                               check=lambda v: model.UpdateResult("latest", version=v))
        self.assertEqual(os.listdir(self._tmp.name), [])

    def test_load_update_state_is_defensive(self):
        self.assertEqual(model.load_update_state(self.path), model.default_update_state())
        os.makedirs(os.path.dirname(self.path))
        with open(self.path, "w", encoding="utf-8") as f:
            json.dump({"format": model.UPDATE_STATE_FORMAT, "last_attempt": "x", "latest_version": 3,
                       "last_notified_version": "1.1.0", "extra": 1}, f)
        state = model.load_update_state(self.path)
        self.assertEqual(state["last_attempt"], 0)
        self.assertEqual(state["latest_version"], "")
        self.assertEqual(state["last_notified_version"], "1.1.0")
        self.assertNotIn("extra", state)
        with open(self.path, "w", encoding="utf-8") as f:
            f.write("[1, 2")
        self.assertEqual(model.load_update_state(self.path), model.default_update_state())

    def test_legacy_state_with_stripped_versions_is_migrated(self):
        # Written by a build before the SemVer fix: the beta user was told about 1.1.0-beta.6,
        # which that build stored as "1.1.0".
        legacy = {"last_attempt": NOW, "last_status": "newer", "last_message": "",
                  "latest_version": "1.1.0", "latest_url": "https://example.invalid/old",
                  "last_notified_version": "1.1.0"}
        current = "1.1.0-beta.6"
        # The bug the migration avoids: (a) a phantom "1.1.0 available" until a check succeeds,
        # (b) the notice for beta.7 is muted until 1.1.0 final.
        self.assertEqual(model.known_newer_version(legacy, current)[0], "1.1.0")
        stale = dict(legacy, latest_version="1.1.0-beta.7")
        self.assertIsNone(model.version_to_notify(stale, current))

        os.makedirs(os.path.dirname(self.path))
        with open(self.path, "w", encoding="utf-8") as f:
            json.dump(legacy, f)
        state = model.load_update_state(self.path)
        self.assertEqual(state["format"], model.UPDATE_STATE_FORMAT)
        self.assertEqual(state["last_attempt"], NOW)            # 24 h throttle unaffected
        self.assertEqual((state["latest_version"], state["latest_url"], state["last_notified_version"],
                          state["last_status"]), ("", "", "", ""))
        self.assertIsNone(model.known_newer_version(state, current))                    # (a)
        found = model.record_update_result(
            state, model.UpdateResult("newer", version="1.1.0-beta.7", url="https://example.invalid/b7"))
        self.assertEqual(model.version_to_notify(found, current), "1.1.0-beta.7")      # (b)

        # Migrated once: a state saved by this build keeps a genuine "1.1.0" notice.
        model.save_update_state(dict(found, last_notified_version="1.1.0", latest_version="1.1.0"),
                                self.path)
        again = model.load_update_state(self.path)
        self.assertEqual((again["latest_version"], again["last_notified_version"]), ("1.1.0", "1.1.0"))
        self.assertIsNone(model.version_to_notify(again, current))

    def test_draft_is_only_the_literal_true(self):
        def pick(draft):
            return model.evaluate_releases("0.1.0", [{"tag_name": "v1.0.0"},
                                                     {"tag_name": "v2.0.0", "draft": draft}]).version
        self.assertEqual(pick(True), "1.0.0")
        self.assertEqual(pick(False), "2.0.0")
        self.assertEqual(pick("true"), "2.0.0")
        self.assertEqual(pick("false"), "2.0.0")
        self.assertEqual(pick(1), "2.0.0")

    def test_state_lives_outside_the_engine_config(self):
        self.assertNotEqual(os.path.dirname(model.UPDATE_STATE_PATH), model.CONFIG_DIR)


class UnexpectedFailureTests(unittest.TestCase):
    """Any failure of the check must end as an "error" result and reset the UI's checking state."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.path = os.path.join(self._tmp.name, "update_check.json")

    def tearDown(self):
        self._tmp.cleanup()

    def check_raising(self, exc):
        def fetch(_version):
            raise exc
        return model.check_for_update("1.0.0", fetch=fetch)

    def test_http_client_errors_are_reported(self):
        import http.client
        for exc in (http.client.IncompleteRead(b"[{"), http.client.BadStatusLine("garbage"),
                    http.client.RemoteDisconnected("closed")):
            result = self.check_raising(exc)
            self.assertEqual(result.status, "error", exc)
            self.assertEqual(result.message, "Không kết nối được tới GitHub", exc)

    def test_bad_payloads_are_reported(self):
        deep = "[" * 200_000 + "]" * 200_000

        def fetch_deep(_version):
            return json.loads(deep)

        def fetch_bad_utf8(_version):
            return json.loads(b"\xff\xfe[".decode("utf-8"))

        for fetch in (fetch_deep, fetch_bad_utf8):
            result = model.check_for_update("1.0.0", fetch=fetch)
            self.assertEqual(result.status, "error", fetch.__name__)
            self.assertEqual(result.message, "Dữ liệu phản hồi không hợp lệ", fetch.__name__)

    def test_any_other_exception_is_a_friendly_error_and_logged(self):
        with self.assertLogs(model.__name__, "WARNING") as logs:
            result = self.check_raising(KeyError("boom"))
        self.assertEqual(result.status, "error")
        self.assertEqual(result.message, model.UPDATE_CHECK_FAILED)
        self.assertNotIn("KeyError", result.message)  # class name only in the log
        self.assertIn("KeyError", "\n".join(logs.output))

    def _with_crashing_run(self, exc, save_first=False):
        orig = model.run_update_check

        def crash(version, state, state_path=model.UPDATE_STATE_PATH, now=None, **_kwargs):
            if save_first:  # like the real one: the attempt is on disk before anything fails
                model.save_update_state(dict(state, last_attempt=now), state_path)
            raise exc

        model.run_update_check = crash
        self.addCleanup(setattr, model, "run_update_check", orig)

    def test_guarded_run_never_raises_and_matches_disk(self):
        self._with_crashing_run(RuntimeError("boom"), save_first=True)
        old = dict(model.default_update_state(), last_attempt=NOW - 2 * DAY)
        with self.assertLogs(model.__name__, "WARNING") as logs:
            result, state = model.run_update_check_guarded("1.0.0", old, self.path, now=NOW)
        self.assertIn("RuntimeError", "\n".join(logs.output))
        self.assertEqual((result.status, result.message), ("error", model.UPDATE_CHECK_FAILED))
        self.assertEqual(state["last_attempt"], NOW)
        self.assertEqual(state["last_status"], "error")
        self.assertEqual(model.load_update_state(self.path), state)
        # the stamp keeps the automatic check throttled
        self.assertFalse(model.auto_check_due(True, state["last_attempt"], NOW + 60))

    def test_gtk_worker_always_reports_back(self):
        import viskey_settings
        for exc in (RuntimeError("boom"), RecursionError(), SystemExit(1)):
            self._with_crashing_run(exc)
            calls = []
            start = int(time.time())
            try:
                with self.assertLogs(model.__name__, "WARNING") if isinstance(exc, Exception) \
                        else contextlib.nullcontext():
                    viskey_settings.update_check_worker({"a": 1}, self.path,
                                                        lambda r, st: calls.append((r, st)))
            except BaseException as e:  # a BaseException still propagates, after done()
                self.assertIs(e, exc)
            self.assertEqual(len(calls), 1, exc)
            result, state = calls[0]
            self.assertEqual(result.status, "error")
            self.assertEqual(state["a"], 1)
            if isinstance(exc, Exception):
                self.assertGreaterEqual(state["last_attempt"], start)

    @unittest.skipUnless(_HAVE_TK, "tkinter not available")
    def test_tk_check_button_is_reset_after_a_crash(self):
        import viskey_settings_tk as tkapp

        class SyncThread:
            """Runs the worker inline (dying on a BaseException like a real thread would)."""
            def __init__(self, target, daemon=None):
                self.target = target

            def start(self):
                try:
                    self.target()
                except BaseException:
                    pass

            def is_alive(self):
                return False

        class Widget:
            def __init__(self):
                self.states, self.text = [], None

            def state(self, s):
                self.states.append(s)

            def configure(self, text=None):
                self.text = text

        class Root:
            def __init__(self):
                self.pending = []

            def after(self, _ms, fn):
                self.pending.append(fn)

        class FakeApp:
            pass

        warnings = []
        orig_box = tkapp.messagebox
        tkapp.messagebox = type("MB", (), {"showwarning": staticmethod(lambda *a: warnings.append(a))})
        self.addCleanup(setattr, tkapp, "messagebox", orig_box)
        orig_thread = tkapp.threading.Thread
        tkapp.threading.Thread = SyncThread
        self.addCleanup(setattr, tkapp.threading, "Thread", orig_thread)
        orig_save = model.save_update_state
        model.save_update_state = lambda *a, **k: None
        self.addCleanup(setattr, model, "save_update_state", orig_save)

        for crash in (RuntimeError("boom"), SystemExit(1)):
            self._with_crashing_run(crash)
            app = FakeApp()
            app.update_btn, app.update_label, app.root = Widget(), Widget(), Root()
            app.update_state = model.default_update_state()
            warnings.clear()
            with self.assertLogs(model.__name__, "WARNING") if isinstance(crash, Exception) \
                    else contextlib.nullcontext():
                tkapp.VisKeySettingsApp.on_check_update(app)
            self.assertEqual(len(app.root.pending), 1, crash)  # exactly one poll, no re-arm
            app.root.pending.pop()()
            self.assertFalse(app.root.pending, crash)
            self.assertEqual(app.update_btn.states, [["disabled"], ["!disabled"]], crash)
            self.assertEqual(len(warnings), 1, crash)
            self.assertNotIn("Error", warnings[0][1], crash)


class FormatLastCheckTests(unittest.TestCase):
    def local(self, *ymdhm):
        return time.mktime(tuple(ymdhm) + (0, 0, 0, -1))

    def test_formats(self):
        now = self.local(2026, 10, 19, 15, 0)
        state = dict(model.default_update_state())
        self.assertEqual(model.format_last_check(state, now), "Lần kiểm tra cuối: chưa kiểm tra")
        state.update(last_attempt=self.local(2026, 10, 19, 9, 5), last_status="latest")
        self.assertEqual(model.format_last_check(state, now),
                         "Lần kiểm tra cuối: hôm nay, 09:05 · đã là bản mới nhất")
        state.update(last_attempt=self.local(2026, 10, 18, 23, 59), last_status="newer", latest_version="1.1.0")
        self.assertEqual(model.format_last_check(state, now),
                         "Lần kiểm tra cuối: hôm qua, 23:59 · có bản mới 1.1.0")
        state.update(last_attempt=self.local(2026, 9, 1, 7, 30), last_status="error",
                     last_message="Không kết nối được tới GitHub")
        self.assertEqual(model.format_last_check(state, now),
                         "Lần kiểm tra cuối: 01/09/2026, 07:30 · không kiểm tra được: Không kết nối được tới GitHub")

    def test_yesterday_across_month_boundary(self):
        now = self.local(2026, 11, 1, 8, 0)
        state = dict(model.default_update_state(), last_attempt=self.local(2026, 10, 31, 20, 0))
        self.assertEqual(model.format_last_check(state, now), "Lần kiểm tra cuối: hôm qua, 20:00")


class NoNetworkInEngineTests(unittest.TestCase):
    def test_ibus_engine_never_checks_for_updates(self):
        with open(os.path.join(PROJECT_ROOT, "linux", "ibus", "ibus_viskey.py"), encoding="utf-8") as f:
            src = f.read()
        for needle in ("urllib", "run_update_check", "check_for_update", "fetch_releases", "socket"):
            self.assertNotIn(needle, src)


if __name__ == "__main__":
    unittest.main(verbosity=1)
