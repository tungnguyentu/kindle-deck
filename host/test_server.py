#!/usr/bin/env python3
"""Tests for the Kindle Deck host service. No real button actions are run."""

from __future__ import annotations

import http.client
import json
import logging
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from datetime import datetime
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

import buttons
import server

SERVER_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "server.py")
TEST_TOKEN = "T" * 32
TEST_BEARER = "Bearer " + TEST_TOKEN


# Keep the tests away from the real configuration of the user.
_store_dir = tempfile.TemporaryDirectory()
buttons.ButtonStore.__init__.__defaults__ = (Path(_store_dir.name) / "buttons.json",)


class FakeRunner:
    def __init__(self) -> None:
        self.calls: list[tuple[list[str], bool]] = []
        self.players: list[str] = []
        self.statuses: dict[str, str] = {}
        self.metadata: dict[str, dict] = {}
        self.error = None

    def run(self, argv: list[str], *, detached: bool = False) -> str:
        argv = list(argv)
        self.calls.append((argv, detached))
        if self.error is not None:
            if callable(self.error):
                exc = self.error(argv)
                if exc is not None:
                    raise exc
            else:
                raise self.error
        if argv == ["busctl", "--user", "list", "--no-legend"]:
            return "\n".join(f"{p} 1234 user :1.1 user@1000.service - -" for p in self.players)
        if argv[:4] == ["busctl", "--user", "--json=short", "get-property"]:
            player = argv[4]
            prop = argv[7]
            if prop == "PlaybackStatus":
                return json.dumps({"type": "s", "data": self.statuses.get(player, "Stopped")})
            if prop == "Metadata":
                return json.dumps({"type": "a{sv}", "data": self.metadata.get(player, {})})
        return ""


class ListHandler(logging.Handler):
    def __init__(self) -> None:
        super().__init__()
        self.messages: list[str] = []

    def emit(self, record: logging.LogRecord) -> None:
        self.messages.append(self.format(record))


class ServerTestCase(unittest.TestCase):
    def setUp(self) -> None:
        self.runner = FakeRunner()
        self.state = {
            "time": "09:41",
            "date": "Thứ Bảy, 26/12",
            "cpu": 18,
            "ram": 42,
            "disk": 61,
            "weather": None,
                "weather_detail": None,
            "media": None,
        }
        self.logger = logging.getLogger(f"kindle_deck.test.{id(self)}")
        self.logger.handlers.clear()
        self.logger.setLevel(logging.INFO)
        self.logger.propagate = False
        self.log_handler = ListHandler()
        self.logger.addHandler(self.log_handler)
        self.server = server.DeckServer(
            0,
            TEST_TOKEN,
            runner=self.runner,
            state_reader=lambda: dict(self.state),
            logger=self.logger,
        )
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(
            target=self.server.serve_forever,
            kwargs={"poll_interval": 0.02},
            daemon=True,
        )
        self.thread.start()

    def tearDown(self) -> None:
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=2)
        self.logger.handlers.clear()

    def request(self, method, path, *, body=None, headers=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        try:
            conn.request(method, path, body=body, headers=headers or {})
            resp = conn.getresponse()
            raw = resp.read()
            data = json.loads(raw.decode("utf-8")) if raw else None
            return resp.status, data
        finally:
            conn.close()

    def raw_request(self, method, path, headers, body=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        try:
            conn.putrequest(method, path)
            has_length = False
            for name, value in headers:
                conn.putheader(name, value)
                if name.lower() == "content-length":
                    has_length = True
            if body is not None and not has_length:
                conn.putheader("Content-Length", str(len(body)))
            conn.endheaders(body)
            resp = conn.getresponse()
            raw = resp.read()
            data = json.loads(raw.decode("utf-8")) if raw else None
            return resp.status, data
        finally:
            conn.close()

    def post_json(self, payload, *, headers=None, content_type="application/json"):
        body = payload if isinstance(payload, bytes) else json.dumps(payload).encode("utf-8")
        all_headers = {"Authorization": TEST_BEARER}
        if content_type is not None:
            all_headers["Content-Type"] = content_type
        if headers:
            all_headers.update(headers)
        return self.request("POST", "/action", body=body, headers=all_headers)


class ContractTests(ServerTestCase):
    def test_every_builtin_has_a_command(self):
        self.assertEqual(set(server.COMMANDS), set(buttons.BUILTINS))
        for button_id, argv in server.COMMANDS.items():
            self.assertIsInstance(argv, list, button_id)
            self.assertTrue(argv and all(isinstance(part, str) for part in argv))
            self.assertNotIn("/bin/sh", argv)
        self.assertEqual(server.DETACHED_IDS, frozenset({"terminal", "browser"}))

    def test_expected_commands_are_used_for_each_button(self):
        expected = {
            "volume_down": ["omarchy-audio-output-volume", "lower"],
            "volume_up": ["omarchy-audio-output-volume", "raise"],
            "mic_mute": ["omarchy-audio-input-mute"],
            "workspace_1": ["hyprctl", "dispatch", 'hl.dsp.focus({ workspace = "1" })'],
            "workspace_2": ["hyprctl", "dispatch", 'hl.dsp.focus({ workspace = "2" })'],
            "terminal": ["omarchy", "launch", "terminal"],
            "browser": ["omarchy", "launch", "browser"],
            "screenshot": ["omarchy", "capture", "screenshot", "fullscreen", "save"],
            "lock": ["omarchy", "system", "lock"],
        }
        self.assertEqual(set(expected) | {"play_pause"}, {b["value"] for b in buttons.DEFAULTS["deck"]})
        for button_id, argv in expected.items():
            with self.subTest(button=button_id):
                self.runner.calls.clear()
                status, data = self.post_json({"id": button_id})
                self.assertEqual(status, 200)
                self.assertEqual(data, {"ok": True})
                self.assertEqual(len(self.runner.calls), 1)
                called_argv, detached = self.runner.calls[0]
                self.assertEqual(called_argv, argv)
                self.assertEqual(detached, button_id in {"terminal", "browser"})

    def test_play_pause_uses_playing_player_then_first(self):
        first = "org.mpris.MediaPlayer2.first"
        second = "org.mpris.MediaPlayer2.playing"
        self.runner.players = [first, second]
        self.runner.statuses = {first: "Stopped", second: "Playing"}

        status, data = self.post_json({"id": "play_pause"})
        self.assertEqual(status, 200)
        self.assertEqual(data, {"ok": True})
        self.assertEqual(
            self.runner.calls,
            [
                (["busctl", "--user", "list", "--no-legend"], False),
                (["busctl", "--user", "--json=short", "get-property", first,
                  "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player",
                  "PlaybackStatus"], False),
                (["busctl", "--user", "--json=short", "get-property", second,
                  "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player",
                  "PlaybackStatus"], False),
                (["busctl", "--user", "call", second, "/org/mpris/MediaPlayer2",
                  "org.mpris.MediaPlayer2.Player", "PlayPause"], False),
            ],
        )

        self.runner.calls.clear()
        self.runner.statuses = {first: "Paused", second: "Stopped"}
        status, data = self.post_json({"id": "play_pause"})
        self.assertEqual(status, 200)
        self.assertEqual(data, {"ok": True})
        self.assertEqual(self.runner.calls[-1][0][3], first)

        self.runner.calls.clear()
        self.runner.players = []
        status, data = self.post_json({"id": "play_pause"})
        self.assertEqual(status, 502)
        self.assertFalse(data["ok"])
        self.assertTrue(data["error"])

    def test_get_state_returns_state_contract(self):
        status, data = self.request(
            "GET", "/state", headers={"Authorization": TEST_BEARER}
        )
        self.assertEqual(status, 200)
        self.assertEqual(data, {**self.state, "agents": None, "show_layout": None})
        self.assertIsNone(self.server.store.kindle()["layout"])
        self.server.store.show("clock")
        for path, wanted in (("/state?layout=deck", "clock"), ("/state?layout=clock", None)):
            _, data = self.request("GET", path, headers={"Authorization": TEST_BEARER})
            self.assertEqual(data["show_layout"], wanted)
        self.request("GET", "/state?layout=clock", headers={"Authorization": TEST_BEARER})
        self.request("GET", "/state?layout=deck", headers={"Authorization": "Bearer " + "W" * 32})
        self.assertEqual(self.server.store.kindle()["layout"], "clock")

    def test_state_reader_failure_returns_json(self):
        self.server.state_reader = lambda: (_ for _ in ()).throw(RuntimeError("boom"))
        status, data = self.request(
            "GET", "/state", headers={"Authorization": TEST_BEARER}
        )
        self.assertEqual(status, 500)
        self.assertFalse(data["ok"])
        self.assertIsInstance(data["error"], str)

    def test_bind_is_loopback_and_client_timeout_is_set(self):
        self.assertEqual(self.server.server_address[0], "127.0.0.1")
        self.assertEqual(server.BIND_HOST, "127.0.0.1")
        self.assertEqual(server.DeckHandler.timeout, 5.0)
        self.assertEqual(server.Runner().timeout, 5.0)


class AuthorizationTests(ServerTestCase):
    def assert_unauthorized(self, status, data):
        self.assertEqual(status, 401)
        self.assertEqual(data, {"ok": False, "error": "Sai mã truy cập"})

    def test_missing_wrong_repeated_and_malformed_are_401(self):
        cases = [
            ("missing", []),
            ("empty", [("Authorization", "")]),
            ("wrong token", [("Authorization", "Bearer " + "W" * 32)]),
            ("wrong scheme", [("Authorization", "Basic " + TEST_TOKEN)]),
            ("token only", [("Authorization", TEST_TOKEN)]),
            ("repeated same", [("Authorization", TEST_BEARER), ("Authorization", TEST_BEARER)]),
            ("repeated different", [("Authorization", TEST_BEARER), ("Authorization", "Bearer " + "W" * 32)]),
            ("comma joined", [("Authorization", f"{TEST_BEARER}, {TEST_BEARER}")]),
        ]
        for label, header_list in cases:
            with self.subTest(case=label):
                status, data = self.raw_request("GET", "/state", header_list)
                self.assert_unauthorized(status, data)

    def test_auth_is_checked_before_path_and_before_action(self):
        status, data = self.raw_request("GET", "/unknown", [])
        self.assert_unauthorized(status, data)

        self.runner.calls.clear()
        body = json.dumps({"id": "volume_down"}).encode("utf-8")
        status, data = self.request(
            "POST",
            "/action",
            body=body,
            headers={"Content-Type": "application/json"},
        )
        self.assert_unauthorized(status, data)
        self.assertEqual(self.runner.calls, [])

    def test_correct_single_header_is_allowed(self):
        status, data = self.raw_request(
            "GET", "/state", [("Authorization", TEST_BEARER)]
        )
        self.assertEqual(status, 200)
        self.assertEqual(data, {**self.state, "agents": None, "show_layout": None})

    def test_token_is_never_logged(self):
        self.raw_request("GET", "/state", [("Authorization", TEST_BEARER)])
        self.raw_request("GET", "/state", [("Authorization", "Bearer " + "W" * 32)])
        self.raw_request("GET", "/state", [])
        self.raw_request("GET", "/state", [("Authorization", TEST_BEARER), ("Authorization", TEST_BEARER)])
        joined = "\n".join(self.log_handler.messages)
        self.assertNotIn(TEST_TOKEN, joined)
        self.assertNotIn("W" * 32, joined)
        self.assertNotIn("Authorization", joined)


class ErrorStatusTests(ServerTestCase):
    def assert_no_calls(self):
        self.assertEqual(self.runner.calls, [])

    def test_400_bad_bodies(self):
        bad_payloads = [
            b"not json",
            b"[]",
            b"null",
            b'{"id": 5}',
            b'{"id": "volume_down", "extra": 1}',
            b"{}",
        ]
        for payload in bad_payloads:
            with self.subTest(payload=payload):
                status, data = self.post_json(payload)
                self.assertEqual(status, 400)
                self.assertFalse(data["ok"])
                self.assertIsInstance(data["error"], str)
        self.assert_no_calls()

        # Missing and duplicate Content-Length are bad bodies too.
        status, _ = self.raw_request(
            "POST",
            "/action",
            [("Authorization", TEST_BEARER), ("Content-Type", "application/json")],
        )
        self.assertEqual(status, 400)
        status, _ = self.raw_request(
            "POST",
            "/action",
            [
                ("Authorization", TEST_BEARER),
                ("Content-Type", "application/json"),
                ("Content-Length", "2"),
                ("Content-Length", "2"),
            ],
        )
        self.assertEqual(status, 400)
        status, _ = self.raw_request(
            "POST",
            "/action",
            [
                ("Authorization", TEST_BEARER),
                ("Content-Type", "application/json"),
                ("Transfer-Encoding", "chunked"),
            ],
        )
        self.assertEqual(status, 400)
        self.assert_no_calls()

    def test_404_unknown_path_and_unknown_id(self):
        status, data = self.request(
            "GET", "/nope", headers={"Authorization": TEST_BEARER}
        )
        self.assertEqual(status, 404)
        self.assertFalse(data["ok"])
        status, data = self.post_json({"id": "nope; touch /tmp/x"})
        self.assertEqual(status, 404)
        self.assertFalse(data["ok"])
        self.assert_no_calls()

    def test_405_wrong_method(self):
        status, data = self.request(
            "GET", "/action", headers={"Authorization": TEST_BEARER}
        )
        self.assertEqual(status, 405)
        self.assertFalse(data["ok"])
        status, data = self.request(
            "POST",
            "/state",
            body=b"{}",
            headers={"Authorization": TEST_BEARER, "Content-Type": "application/json"},
        )
        self.assertEqual(status, 405)
        self.assertFalse(data["ok"])
        self.assert_no_calls()

    def test_413_oversized_body_and_256_boundary(self):
        base = b'{"id":"volume_down"}'
        oversized = base + b" " * (300 - len(base))
        status, data = self.post_json(oversized)
        self.assertEqual(status, 413)
        self.assertFalse(data["ok"])
        self.assert_no_calls()

        exact = base + b" " * (server.MAX_BODY_BYTES - len(base))
        self.assertEqual(len(exact), 256)
        status, data = self.post_json(exact)
        self.assertEqual(status, 200)
        self.assertEqual(data, {"ok": True})
        self.assertEqual(len(self.runner.calls), 1)

    def test_415_wrong_or_missing_content_type(self):
        for content_type in ("text/plain", None, "application/jsonx"):
            with self.subTest(content_type=content_type):
                status, data = self.post_json(
                    {"id": "volume_down"}, content_type=content_type
                )
                self.assertEqual(status, 415)
                self.assertFalse(data["ok"])
        self.assert_no_calls()

    def test_415_accepts_json_with_charset(self):
        status, data = self.post_json(
            {"id": "volume_down"}, content_type="application/json; charset=utf-8"
        )
        self.assertEqual(status, 200)
        self.assertEqual(data, {"ok": True})

    def test_502_command_failed(self):
        self.runner.error = server.CommandFailed("boom")
        status, data = self.post_json({"id": "volume_down"})
        self.assertEqual(status, 502)
        self.assertFalse(data["ok"])
        self.assertIsInstance(data["error"], str)

    def test_504_command_timeout(self):
        self.runner.error = server.CommandTimeout("slow")
        status, data = self.post_json({"id": "workspace_1"})
        self.assertEqual(status, 504)
        self.assertFalse(data["ok"])
        self.assertIsInstance(data["error"], str)

    def test_play_pause_no_player_is_502(self):
        status, data = self.post_json({"id": "play_pause"})
        self.assertEqual(status, 502)
        self.assertFalse(data["ok"])

    def test_logs_do_not_contain_request_body(self):
        status, _ = self.post_json(b'{"id":"volume_down","secret":"BODY_SENTINEL"')
        self.assertEqual(status, 400)
        self.assertTrue(self.log_handler.messages)
        joined = "\n".join(self.log_handler.messages)
        self.assertNotIn("BODY_SENTINEL", joined)
        self.assertNotIn("volume_down", joined)


class RunnerTests(unittest.TestCase):
    @mock.patch("server.subprocess.run")
    def test_runner_timeout_is_five_seconds_and_mapped(self, mock_run):
        mock_run.return_value = SimpleNamespace(returncode=0, stdout="ok\n")
        runner = server.Runner()
        self.assertEqual(runner.run(["wpctl", "status"]), "ok\n")
        args, kwargs = mock_run.call_args
        self.assertEqual(args[0], ["wpctl", "status"])
        self.assertEqual(kwargs["timeout"], 5.0)
        self.assertIs(kwargs["shell"], False)
        self.assertEqual(kwargs["stdin"], subprocess.DEVNULL)

        mock_run.side_effect = subprocess.TimeoutExpired(cmd=["x"], timeout=5)
        with self.assertRaises(server.CommandTimeout):
            runner.run(["wpctl", "status"])

        mock_run.side_effect = OSError("missing tool")
        with self.assertRaises(server.CommandFailed):
            runner.run(["missing-tool"])

        mock_run.side_effect = None
        mock_run.return_value = SimpleNamespace(returncode=1, stdout="")
        with self.assertRaises(server.CommandFailed):
            runner.run(["false"])

    @mock.patch("server.subprocess.Popen")
    def test_detached_launch_uses_new_session_without_shell(self, mock_popen):
        runner = server.Runner()
        result = runner.run(["omarchy", "launch", "terminal"], detached=True)
        self.assertEqual(result, "")
        args, kwargs = mock_popen.call_args
        self.assertEqual(args[0], ["omarchy", "launch", "terminal"])
        self.assertIs(kwargs["shell"], False)
        self.assertIs(kwargs["start_new_session"], True)
        self.assertEqual(kwargs["stdin"], subprocess.DEVNULL)
        self.assertEqual(kwargs["stdout"], subprocess.DEVNULL)
        self.assertEqual(kwargs["stderr"], subprocess.DEVNULL)
        mock_popen.return_value.wait.assert_not_called()
        mock_popen.return_value.communicate.assert_not_called()

        mock_popen.side_effect = OSError("missing")
        with self.assertRaises(server.CommandFailed):
            runner.run(["omarchy", "launch", "terminal"], detached=True)


class StateSourceTests(unittest.TestCase):
    def test_clock_uses_vietnamese_weekdays(self):
        self.assertEqual(
            server.format_clock(datetime(2026, 12, 26, 9, 41)),
            ("09:41", "Thứ Bảy, 26/12"),
        )
        self.assertEqual(
            server.format_clock(datetime(2026, 12, 27, 0, 5))[1],
            "Chủ Nhật, 27/12",
        )
        self.assertEqual(
            server.format_clock(datetime(2026, 12, 21, 23, 59)),
            ("23:59", "Thứ Hai, 21/12"),
        )

    def test_cpu_percent_from_difference_between_samples(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "stat")
            with open(path, "w", encoding="ascii") as handle:
                handle.write("cpu  100 0 0 100 0 0 0 0 0 0\n")
            second = "cpu  150 0 0 150 0 0 0 0 0 0\n"

            def write_second(_interval):
                with open(path, "w", encoding="ascii") as handle:
                    handle.write(second)

            self.assertEqual(server.read_cpu_percent(path, sleep=write_second, interval=0), 50)
            self.assertIsNone(server.read_cpu_percent(path, sleep=lambda _: None, interval=0))
            self.assertIsNone(server.read_cpu_percent(os.path.join(tmp, "missing"), sleep=lambda _: None))

    def test_ram_percent_from_memavailable(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "meminfo")
            with open(path, "w", encoding="ascii") as handle:
                handle.write("MemTotal:       1000 kB\nMemAvailable:    250 kB\n")
            self.assertEqual(server.read_ram_percent(path), 75)
            with open(path, "w", encoding="ascii") as handle:
                handle.write("MemTotal:       1000 kB\n")
            self.assertIsNone(server.read_ram_percent(path))
            with open(path, "w", encoding="ascii") as handle:
                handle.write("MemTotal: zero kB\n")
            self.assertIsNone(server.read_ram_percent(path))

    def test_disk_percent_from_root_statvfs(self):
        fake = SimpleNamespace(f_blocks=100, f_frsize=4096, f_bfree=40)
        with mock.patch("server.os.statvfs", return_value=fake):
            self.assertEqual(server.read_disk_percent("/"), 60)
        with mock.patch("server.os.statvfs", side_effect=OSError("nope")):
            self.assertIsNone(server.read_disk_percent("/"))

    def test_media_selects_playing_and_parses_metadata(self):
        runner = FakeRunner()
        a = "org.mpris.MediaPlayer2.a"
        b = "org.mpris.MediaPlayer2.b"
        runner.players = [a, b]
        runner.statuses = {a: "Stopped", b: "Playing"}
        runner.metadata = {
            a: {"xesam:title": {"type": "s", "data": "First"}},
            b: {
                "xesam:title": {"type": "s", "data": "Morning Loop"},
                "xesam:artist": {"type": "as", "data": ["Demo Artist", "Guest"]},
            },
        }
        self.assertEqual(
            server.read_media(runner),
            {"title": "Morning Loop", "artist": "Demo Artist, Guest", "playing": True},
        )
        runner.statuses = {a: "Paused", b: "Playing"}
        runner.metadata[a] = {"xesam:title": {"type": "s", "data": "Only"}}
        runner.players = [a]
        self.assertEqual(
            server.read_media(runner),
            {"title": "Only", "artist": "", "playing": False},
        )
        runner.players = []
        self.assertIsNone(server.read_media(runner))
        runner.error = server.CommandTimeout("slow")
        self.assertIsNone(server.read_media(runner))

    def test_build_state_contract_with_weather_null(self):
        runner = FakeRunner()
        state = server.build_state(
            runner,
            now=datetime(2026, 12, 26, 9, 41),
            cpu=lambda: 18,
            ram=lambda: 42,
            disk=lambda: 61,
        )
        self.assertEqual(
            state,
            {
                "time": "09:41",
                "date": "Thứ Bảy, 26/12",
                "date_short": "T7, 26/12",
                "cpu": 18,
                "ram": 42,
                "disk": 61,
                "weather": None,
                "weather_detail": None,
                "media": None,
                "layouts": buttons.ButtonStore().for_kindle(),
            },
        )


class TokenFileTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = os.path.join(self.tmp.name, "token")

    def write(self, content, mode=0o600):
        with open(self.path, "w", encoding="utf-8") as handle:
            handle.write(content)
        os.chmod(self.path, mode)

    def test_load_valid_token_is_stripped(self):
        token = "A" * 32
        self.write("  " + token + "\n")
        self.assertEqual(server.load_token_file(self.path), token)
        long_token = "B" * 128
        self.write(long_token + "\n")
        self.assertEqual(server.load_token_file(self.path), long_token)

    def test_missing_and_non_file_are_refused(self):
        with self.assertRaises(ValueError):
            server.load_token_file(self.path)
        with self.assertRaises(ValueError):
            server.load_token_file(self.tmp.name)
        for raw in (None, "", "   "):
            with self.subTest(raw=raw):
                with self.assertRaises(ValueError):
                    server.load_token_file(raw)

    def test_bad_modes_are_refused(self):
        for mode in (0o644, 0o640, 0o604, 0o660, 0o606, 0o644):
            with self.subTest(mode=oct(mode)):
                self.write("A" * 32, mode)
                with self.assertRaises(ValueError):
                    server.load_token_file(self.path)
        self.write("A" * 32, 0o400)
        self.assertEqual(server.load_token_file(self.path), "A" * 32)

    def test_invalid_token_values_are_refused(self):
        bad_tokens = (
            "",
            "   ",
            "A" * 31,
            "A" * 129,
            "A" * 31 + "!",
            "A" * 16 + " " + "A" * 16,
            "A" * 32 + "," + "B" * 32,
            "A" * 31 + "á",
        )
        for token in bad_tokens:
            with self.subTest(token_len=len(token)):
                self.write(token)
                with self.assertRaises(ValueError):
                    server.load_token_file(self.path)

    def test_parse_token_bounds(self):
        self.assertEqual(server.parse_token(" " + "A" * 32 + "\n"), "A" * 32)
        self.assertEqual(server.parse_token("Z" * 128), "Z" * 128)
        for raw in (None, "", "A" * 31, "A" * 129, "A" * 32 + "!"):
            with self.subTest(raw=raw):
                with self.assertRaises(ValueError):
                    server.parse_token(raw)


class StartupTests(unittest.TestCase):
    def run_cli(self, args, env_overrides=None, drop_env=()):
        env = os.environ.copy()
        for key in drop_env:
            env.pop(key, None)
        if env_overrides:
            env.update(env_overrides)
        return subprocess.run(
            [sys.executable, SERVER_PATH, *args],
            env=env,
            capture_output=True,
            text=True,
            timeout=10,
        )

    def test_parse_bind_address_accepts_loopback_and_private_ipv4(self):
        self.assertEqual(server.parse_bind_address(None), "127.0.0.1")
        for value, expected in (
            ("127.0.0.1", "127.0.0.1"),
            (" 127.0.0.5 ", "127.0.0.5"),
            ("10.0.0.1", "10.0.0.1"),
            ("172.16.0.1", "172.16.0.1"),
            ("192.168.1.10", "192.168.1.10"),
        ):
            with self.subTest(value=value):
                self.assertEqual(server.parse_bind_address(value), expected)

    def test_parse_bind_address_refuses_public_unspecified_and_ipv6(self):
        for value in (
            "0.0.0.0",
            " 0.0.0.0 ",
            "",
            "   ",
            "::",
            "::1",
            "localhost",
            "8.8.8.8",
            "1.1.1.1",
            "224.0.0.1",
            "not-an-ip",
            "192.168.1.999",
        ):
            with self.subTest(value=value):
                with self.assertRaises(ValueError):
                    server.parse_bind_address(value)

    def test_deck_server_refuses_bad_bind_and_bad_token(self):
        with self.assertRaises(ValueError):
            server.DeckServer(0, TEST_TOKEN, bind_address="0.0.0.0")
        with self.assertRaises(ValueError):
            server.DeckServer(0, TEST_TOKEN, bind_address="8.8.8.8")
        with self.assertRaises(ValueError):
            server.DeckServer(0, "short", bind_address="127.0.0.1")

    def test_cli_refuses_missing_or_invalid_token_file(self):
        missing_env = self.run_cli(["--port", "0"], drop_env=("KINDLE_DECK_TOKEN_FILE",))
        self.assertNotEqual(missing_env.returncode, 0)
        self.assertIn("KINDLE_DECK_TOKEN_FILE", missing_env.stderr)

        with tempfile.TemporaryDirectory() as tmp:
            missing_file = os.path.join(tmp, "absent")
            missing = self.run_cli(
                ["--port", "0"],
                {"KINDLE_DECK_TOKEN_FILE": missing_file},
            )
            self.assertNotEqual(missing.returncode, 0)
            self.assertNotIn(TEST_TOKEN, missing.stderr)

            path = os.path.join(tmp, "token")
            with open(path, "w", encoding="utf-8") as handle:
                handle.write(TEST_TOKEN + "\n")
            os.chmod(path, 0o644)
            bad_mode = self.run_cli(["--port", "0"], {"KINDLE_DECK_TOKEN_FILE": path})
            self.assertNotEqual(bad_mode.returncode, 0)
            self.assertIn("group or others", bad_mode.stderr)
            self.assertNotIn(TEST_TOKEN, bad_mode.stderr)

            os.chmod(path, 0o600)
            with open(path, "w", encoding="utf-8") as handle:
                handle.write("too-short\n")
            bad_token = self.run_cli(["--port", "0"], {"KINDLE_DECK_TOKEN_FILE": path})
            self.assertNotEqual(bad_token.returncode, 0)
            self.assertNotIn("too-short", bad_token.stderr)

    def test_cli_refuses_bad_bind_addresses(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "token")
            with open(path, "w", encoding="utf-8") as handle:
                handle.write(TEST_TOKEN + "\n")
            os.chmod(path, 0o600)
            for bind in ("0.0.0.0", "8.8.8.8", "::1", "localhost"):
                with self.subTest(bind=bind):
                    done = self.run_cli(
                        ["--bind", bind, "--port", "0"],
                        {"KINDLE_DECK_TOKEN_FILE": path},
                    )
                    self.assertNotEqual(done.returncode, 0)
                    self.assertIn("bind", done.stderr)
                    self.assertNotIn(TEST_TOKEN, done.stderr)


class LiveServerTests(unittest.TestCase):
    def _free_port(self) -> int:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
            sock.bind(("127.0.0.1", 0))
            return sock.getsockname()[1]

    def test_real_server_state_and_401_with_curl(self):
        curl = shutil.which("curl")
        self.assertIsNotNone(curl, "curl is required for the live check")
        port = self._free_port()
        with tempfile.TemporaryDirectory() as tmp:
            token_path = os.path.join(tmp, "token")
            with open(token_path, "w", encoding="utf-8") as handle:
                handle.write(TEST_TOKEN + "\n")
            os.chmod(token_path, 0o600)
            env = os.environ.copy()
            env["KINDLE_DECK_TOKEN_FILE"] = token_path
            proc = subprocess.Popen(
                [sys.executable, SERVER_PATH, "--bind", "127.0.0.1", "--port", str(port)],
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            try:
                deadline = time.monotonic() + 8
                ready = False
                while time.monotonic() < deadline:
                    if proc.poll() is not None:
                        break
                    try:
                        with socket.create_connection(("127.0.0.1", port), timeout=0.2):
                            ready = True
                            break
                    except OSError:
                        time.sleep(0.05)
                if not ready:
                    out, err = proc.communicate(timeout=2)
                    self.fail(f"server did not start: {proc.returncode} {err} {out}")

                def curl_get(headers):
                    argv = [curl, "-sS", "-i", "--max-time", "8"]
                    for header in headers:
                        argv.extend(["-H", header])
                    argv.append(f"http://127.0.0.1:{port}/state")
                    done = subprocess.run(argv, capture_output=True, text=True, timeout=12)
                    self.assertEqual(done.returncode, 0, done.stderr)
                    return done.stdout

                def split_response(raw):
                    head, sep, raw_body = raw.partition("\r\n\r\n")
                    if not sep:
                        head, sep, raw_body = raw.partition("\n\n")
                    return head, raw_body

                good = curl_get([f"Authorization: {TEST_BEARER}"])
                head, raw_body = split_response(good)
                self.assertIn(" 200 ", head.splitlines()[0])
                body = json.loads(raw_body)
                self.assertEqual(
                    set(body), {"time", "date", "date_short", "cpu", "ram", "disk", "weather", "weather_detail", "media", "layouts", "agents", "show_layout"}
                )
                self.assertRegex(body["time"], r"^\d{2}:\d{2}$")
                self.assertRegex(
                    body["date"],
                    r"^(?:Thứ Hai|Thứ Ba|Thứ Tư|Thứ Năm|Thứ Sáu|Thứ Bảy|Chủ Nhật), \d{2}/\d{2}$",
                )
                for key in ("cpu", "ram", "disk"):
                    value = body[key]
                    if value is not None:
                        self.assertIs(type(value), int)
                        self.assertTrue(0 <= value <= 100)
                self.assertIsNone(body["weather"])
                if body["media"] is not None:
                    self.assertEqual(set(body["media"]), {"title", "artist", "playing"})
                    self.assertIsInstance(body["media"]["title"], str)
                    self.assertIsInstance(body["media"]["artist"], str)
                    self.assertIsInstance(body["media"]["playing"], bool)

                missing = curl_get([])
                head, raw_body = split_response(missing)
                self.assertIn(" 401 ", head.splitlines()[0])
                self.assertEqual(
                    json.loads(raw_body), {"ok": False, "error": "Sai mã truy cập"}
                )

                wrong = curl_get(["Authorization: Bearer " + "W" * 32])
                head, raw_body = split_response(wrong)
                self.assertIn(" 401 ", head.splitlines()[0])
                self.assertEqual(
                    json.loads(raw_body), {"ok": False, "error": "Sai mã truy cập"}
                )
            finally:
                if proc.poll() is None:
                    proc.terminate()
                    try:
                        out, err = proc.communicate(timeout=5)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        out, err = proc.communicate(timeout=5)
                else:
                    out, err = proc.communicate(timeout=2)
            self.assertNotIn(TEST_TOKEN, out)
            self.assertNotIn(TEST_TOKEN, err)


if __name__ == "__main__":
    unittest.main(verbosity=2)
