"""Tests for the button list and the local editor page."""

import http.client
import json
import shutil
import subprocess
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


def layouts(**changed):
    return {**{key: [] for key in buttons.SLOTS}, **changed}


class ButtonTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        self.store = buttons.ButtonStore(self.dir / "deck/buttons.json")

    def test_defaults_are_valid_and_used_without_a_usable_file(self):
        self.assertEqual(buttons.clean_layouts(buttons.DEFAULTS), buttons.DEFAULTS)
        self.assertEqual(self.store.load(), buttons.DEFAULTS)
        self.store.path.parent.mkdir()
        for text in ("", "{", "null", "{}", '[{"type": "command"}]'):
            self.store.path.write_text(text)
            self.assertEqual(self.store.load(), buttons.DEFAULTS)

    def test_one_broken_layout_does_not_affect_the_others(self):
        self.store.save(layouts(clock=[URL]))
        raw = json.loads(self.store.path.read_text())
        self.store.path.write_text(json.dumps({**raw, "deck": [{}]}))
        self.assertEqual(self.store.load(), layouts(clock=[URL], deck=buttons.DEFAULTS["deck"]))

    def test_old_file_with_one_shared_list(self):
        deck = buttons.DEFAULTS["deck"]
        shared = [URL, APP, COMMAND, deck[1], *deck[3:9]]
        self.store.path.parent.mkdir()
        self.store.path.write_text(json.dumps(shared))
        loaded = self.store.load()
        self.assertEqual(loaded["deck"], shared)
        self.assertEqual(loaded["clock"], shared[:6])
        # volume_down is already one of the three large controls.
        self.assertEqual(loaded["music"], buttons.DEFAULTS["music"][:3] + deck[3:5])
        self.assertEqual(self.store.save(loaded), loaded)

    @unittest.skipUnless(shutil.which("luajit"), "luajit is not installed")
    def test_layouts_file_matches_the_plugin(self):
        root = Path(buttons.__file__).resolve().parent.parent
        fresh = subprocess.check_output(["luajit", root / "tools/export_layouts.lua"], text=True)
        self.assertEqual(json.loads(fresh), buttons.LAYOUTS)
        for layout in buttons.LAYOUTS:
            slots = [item["slot"] for item in layout["items"] if "slot" in item]
            self.assertEqual(sorted(slots), list(range(1, layout["slots"] + 1)))

    def test_kindle_seen(self):
        self.assertIsNone(self.store.kindle())
        self.store.mark_seen("clock")
        self.assertEqual(self.store.kindle()["layout"], "clock")
        self.assertLess(self.store.kindle()["age"], 5)
        for unknown in (None, "<b>"):
            self.store.mark_seen(unknown)
            self.assertIsNone(self.store.kindle()["layout"])

    def test_icon_list_matches_the_files(self):
        names = [icon["name"] for icon in buttons.ICON_LIST]
        self.assertEqual(sorted(names), sorted(path.stem for path in buttons.ICON_DIR.glob("*.svg")))
        self.assertTrue(all(icon["label"] for icon in buttons.ICON_LIST))

    def test_builtin_icons_exist(self):
        for name, (label, icon) in buttons.BUILTINS.items():
            self.assertIn(icon, buttons.ICONS, name)

    def test_save_is_private_and_keeps_order(self):
        wanted = layouts(deck=[URL, APP, COMMAND], clock=[APP])
        self.store.save(wanted)
        self.assertEqual(self.store.load(), wanted)
        self.assertEqual(self.store.path.stat().st_mode & 0o777, 0o600)
        self.assertEqual(len(list(self.store.path.parent.iterdir())), 1)
        self.store.save(layouts())
        self.assertEqual(self.store.load(), layouts())

    def test_kindle_never_sees_the_command(self):
        self.store.save(layouts(dark=[COMMAND, APP]))
        self.assertEqual(len(self.store.for_kindle()["dark"]), 2)
        for button in self.store.for_kindle()["dark"]:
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
        for whole in (None, [], {}, {"deck": []}, layouts(other=[])):
            with self.assertRaises(buttons.InvalidButton):
                buttons.clean_layouts(whole)
        with self.assertRaises(buttons.InvalidButton) as caught:
            buttons.clean_layouts(layouts(clock=buttons.DEFAULTS["deck"]))
        self.assertEqual(caught.exception.layout, "clock")

    def test_layout_change_from_the_pc(self):
        self.store.mark_seen("deck")
        self.store.show("deck")
        self.assertIsNone(self.store.wanted)
        self.store.show("clock")
        self.store.mark_seen("deck")
        self.assertEqual(self.store.wanted, "clock")
        self.store.mark_seen("clock")
        self.assertIsNone(self.store.wanted)
        # A choice on the Kindle after the request wins.
        self.store.show("music")
        self.store.mark_seen("dark")
        self.assertIsNone(self.store.wanted)
        for unknown in ("x", None, [], {}):
            with self.assertRaises(buttons.InvalidButton):
                self.store.show(unknown)

    def test_commands_run_without_a_shell(self):
        calls = []

        class Runner:
            def run(self, argv, *, detached=False):
                calls.append((argv, detached))

        self.store.save(layouts(weather=[APP, URL, COMMAND]))
        for button in self.store.for_kindle()["weather"]:
            server.perform_action(Runner(), button["id"], self.store)
        self.assertEqual(calls, [
            (["uwsm-app", "--", APP["value"]], True),
            (["omarchy", "launch", "browser", URL["value"]], True),
            (["echo", "a b", ";", "$HOME"], True),
        ])

    def test_removed_button_no_longer_runs(self):
        self.store.save(layouts(deck=[COMMAND]))
        old = buttons.button_id(COMMAND)
        self.store.save(layouts(deck=[{**COMMAND, "value": "echo new"}]))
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
        for name in [icon["name"] for icon in config["icons"]]:
            self.assertEqual(self.request("GET", f"/icons/{name}.svg")[0].status, 200)

    def test_save_and_error_position(self):
        response, body = self.request("PUT", "/api/buttons", json.dumps(layouts(clock=[URL, APP])))
        self.assertEqual((response.status, json.loads(body)["buttons"]), (200, layouts(clock=[URL, APP])))
        response, body = self.request("PUT", "/api/buttons", json.dumps(layouts(clock=[URL, {**APP, "label": ""}])))
        error = json.loads(body)
        self.assertEqual((response.status, error["layout"], error["index"]), (400, "clock", 1))
        self.assertEqual(self.store.load(), layouts(clock=[URL, APP]))

    def test_kindle_status(self):
        self.assertIsNone(json.loads(self.request("GET", "/api/kindle")[1]))
        self.store.mark_seen("music")
        self.assertEqual(json.loads(self.request("GET", "/api/kindle")[1])["layout"], "music")
        response, body = self.request("PUT", "/api/show", '"clock"')
        self.assertEqual((response.status, json.loads(body)["wanted"]), (200, "clock"))
        self.assertEqual(self.request("PUT", "/api/show", '"x"')[0].status, 400)
        self.assertEqual(self.request("PUT", "/api/show", '"deck"', Origin="http://evil.example")[0].status, 403)
        self.assertEqual(self.store.wanted, "clock")

    def test_other_sites_are_refused(self):
        body = json.dumps(layouts(deck=[COMMAND]))
        for headers in ({"Host": "evil.example"}, {"Origin": "http://evil.example"}, {"Origin": None}, {"Origin": "null"}):
            with self.subTest(headers=headers):
                self.assertEqual(self.request("PUT", "/api/buttons", body, **headers)[0].status, 403)
        self.assertEqual(self.request("GET", "/api/config", Host="evil.example")[0].status, 403)
        self.assertFalse(self.store.path.exists())

    def test_bad_requests(self):
        self.assertEqual(self.request("PUT", "/api/buttons", "{")[0].status, 400)
        self.assertEqual(self.request("PUT", "/api/buttons", b"\xff")[0].status, 400)
        self.assertEqual(self.request("PUT", "/api/buttons", **{"Content-Length": str(editor.MAX_BODY + 1)})[0].status, 400)
        self.assertEqual(self.request("PUT", "/other", "[]")[0].status, 404)
        for path in ("/icons/../main.lua", "/icons/none.svg", "/server.py"):
            self.assertEqual(self.request("GET", path)[0].status, 404)


if __name__ == "__main__":
    unittest.main()
