"""Tests for the button list and the local editor page."""

import http.client
import json
import tempfile
import threading
import unittest
from pathlib import Path

import buttons
import editor
import server

APP = {"type": "app", "value": "org.gnome.Files.desktop", "label": "Tệp", "icon": "folder"}
URL = {"type": "url", "value": "https://example.com/a?b=1", "label": "Web", "icon": "link"}
COMMAND = {"type": "command", "value": "echo 'a b' ';' $HOME", "label": "Lệnh", "icon": "bolt"}


class ButtonTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        self.store = buttons.ButtonStore(self.dir / "deck/buttons.json")

    def test_defaults_are_valid_and_used_without_a_usable_file(self):
        self.assertEqual(buttons.clean_buttons(buttons.DEFAULTS), buttons.DEFAULTS)
        self.assertEqual(self.store.load(), buttons.DEFAULTS)
        self.store.path.parent.mkdir()
        for text in ("", "{", "null", '[{"type": "command"}]'):
            self.store.path.write_text(text)
            self.assertEqual(self.store.load(), buttons.DEFAULTS)

    def test_builtin_icons_exist(self):
        for name, (label, icon) in buttons.BUILTINS.items():
            self.assertIn(icon, buttons.ICONS, name)

    def test_save_is_private_and_keeps_order(self):
        self.store.save([URL, APP, COMMAND])
        self.assertEqual(self.store.load(), [URL, APP, COMMAND])
        self.assertEqual(self.store.path.stat().st_mode & 0o777, 0o600)
        self.assertEqual(len(list(self.store.path.parent.iterdir())), 1)
        self.store.save([])
        self.assertEqual(self.store.load(), [])

    def test_kindle_never_sees_the_command(self):
        self.store.save([COMMAND, APP])
        for button in self.store.for_kindle():
            self.assertEqual(set(button), {"id", "label", "icon"})
            self.assertRegex(button["id"], r"^[a-z0-9_]{1,32}$")
        self.assertNotIn("HOME", json.dumps(self.store.for_kindle()))

    def test_id_changes_with_the_action_only(self):
        self.assertEqual(buttons.button_id(APP), buttons.button_id({**APP, "label": "x", "icon": "app"}))
        self.assertNotEqual(buttons.button_id(APP), buttons.button_id({**APP, "type": "command"}))

    def test_rejected_buttons(self):
        bad = [
            None, {}, {**APP, "type": "shell"}, {**APP, "type": []}, {**APP, "label": " "}, {**APP, "label": "x" * 41},
            {**APP, "label": "a\nb"}, {**APP, "icon": "../x"}, {**APP, "icon": None}, {**APP, "value": "--help.desktop"},
            {**APP, "value": "../a.desktop"}, {**APP, "value": "files"}, {**URL, "value": "javascript:alert(1)"},
            {**URL, "value": "file:///etc/passwd"}, {**URL, "value": "--private"}, {**URL, "value": "https://"},
            {**URL, "value": "http://["}, {**COMMAND, "value": "echo 'a"}, {**COMMAND, "value": "''"},
            {"type": "builtin", "value": "reboot", "label": "x", "icon": "app"},
        ]
        for item in bad:
            with self.subTest(item=item), self.assertRaises(buttons.InvalidButton) as caught:
                buttons.clean_buttons([URL, item])
            self.assertEqual(caught.exception.index, 1)
        for whole in ({}, [URL, URL], [URL] * 11):
            with self.assertRaises(buttons.InvalidButton):
                buttons.clean_buttons(whole)

    def test_commands_run_without_a_shell(self):
        calls = []

        class Runner:
            def run(self, argv, *, detached=False):
                calls.append((argv, detached))

        self.store.save([APP, URL, COMMAND])
        for button in self.store.for_kindle():
            server.perform_action(Runner(), button["id"], self.store)
        self.assertEqual(calls, [
            (["uwsm-app", "--", APP["value"]], True),
            (["omarchy", "launch", "browser", URL["value"]], True),
            (["echo", "a b", ";", "$HOME"], True),
        ])

    def test_removed_button_no_longer_runs(self):
        self.store.save([COMMAND])
        old = buttons.button_id(COMMAND)
        self.store.save([{**COMMAND, "value": "echo new"}])
        with self.assertRaises(server.UnknownButton):
            server.perform_action(None, old, self.store)

    def test_app_list(self):
        first, second = self.dir / "a", self.dir / "b"
        entry = "[Desktop Entry]\nType=Application\nName={}\n{}\n[Desktop Action x]\nName=No\n"
        for folder in (first / "sub", second):
            folder.mkdir(parents=True)
        (first / "hidden.desktop").write_text(entry.format("Hidden", "NoDisplay=true"))
        (first / "sub/tool.desktop").write_text(entry.format("tool", ""))
        (second / "hidden.desktop").write_text(entry.format("Masked", ""))
        (second / "zed.desktop").write_text(entry.format("Zed", ""))
        self.assertEqual(buttons.list_apps([first, second, self.dir / "none"]), [
            {"value": "sub-tool.desktop", "label": "tool"}, {"value": "zed.desktop", "label": "Zed"},
        ])


class EditorTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.store = buttons.ButtonStore(Path(tmp.name) / "buttons.json")
        self.server = editor.EditorServer(0, self.store, apps=lambda: [{"value": "a.desktop", "label": "A"}])
        self.addCleanup(self.server.server_close)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.shutdown)
        self.host = f"127.0.0.1:{self.server.server_address[1]}"

    def request(self, method, path, body=None, **headers):
        connection = http.client.HTTPConnection(self.host, timeout=5)
        self.addCleanup(connection.close)
        headers = {"Host": self.host, "Origin": f"http://{self.host}", **headers}
        connection.request(method, path, body, {k: v for k, v in headers.items() if v is not None})
        response = connection.getresponse()
        return response, response.read()

    def test_listens_on_loopback_only(self):
        self.assertEqual(self.server.server_address[0], "127.0.0.1")

    def test_page_and_config(self):
        response, page = self.request("GET", "/")
        self.assertEqual(response.status, 200)
        self.assertNotIn(b"{{nonce}}", page)
        self.assertIn("frame-ancestors 'none'", response.headers["Content-Security-Policy"])
        config = json.loads(self.request("GET", "/api/config")[1])
        self.assertEqual(config["buttons"], buttons.DEFAULTS)
        self.assertEqual(config["apps"], [{"value": "a.desktop", "label": "A"}])
        for name in config["icons"]:
            self.assertEqual(self.request("GET", f"/icons/{name}.svg")[0].status, 200)

    def test_save_and_error_position(self):
        response, body = self.request("PUT", "/api/buttons", json.dumps([URL, APP]))
        self.assertEqual((response.status, json.loads(body)["buttons"]), (200, [URL, APP]))
        response, body = self.request("PUT", "/api/buttons", json.dumps([URL, {**APP, "label": ""}]))
        self.assertEqual((response.status, json.loads(body)["index"]), (400, 1))
        self.assertEqual(self.store.load(), [URL, APP])

    def test_other_sites_are_refused(self):
        body = json.dumps([COMMAND])
        for headers in ({"Host": "evil.example"}, {"Origin": "http://evil.example"}, {"Origin": None}, {"Origin": "null"}):
            with self.subTest(headers=headers):
                self.assertEqual(self.request("PUT", "/api/buttons", body, **headers)[0].status, 403)
        self.assertEqual(self.request("GET", "/api/config", Host="evil.example")[0].status, 403)
        self.assertFalse(self.store.path.exists())

    def test_bad_requests(self):
        self.assertEqual(self.request("PUT", "/api/buttons", "{")[0].status, 400)
        self.assertEqual(self.request("PUT", "/api/buttons", b"\xff")[0].status, 400)
        self.assertEqual(self.request("PUT", "/api/buttons", "x" * (editor.MAX_BODY + 1))[0].status, 400)
        self.assertEqual(self.request("PUT", "/other", "[]")[0].status, 404)
        for path in ("/icons/../main.lua", "/icons/none.svg", "/server.py"):
            self.assertEqual(self.request("GET", path)[0].status, 404)


if __name__ == "__main__":
    unittest.main()
