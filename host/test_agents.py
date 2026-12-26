"""Tests for the agent board. Tern and Hyprland are never called."""

import json
import unittest

from agents import AGENT_ID, RAISE_WINDOW, AgentBoard


def agent(pane, state, **values):
    return {
        "pane": pane, "state": state, "title": f"Việc {pane}", "cwd": "/home/me/web", "program": "cct", "host": 0,
        "window": "3", "alert": False, "at_prompt": True, "model": "m", "running": {"line": "cct"}, **values,
    }


class FakeTern:
    def __init__(self, *agents):
        self.agents, self.blocks, self.screen, self.calls = list(agents), [], "", []

    def run(self, argv, *, detached=False):
        self.calls.append(argv)
        if argv == RAISE_WINDOW:
            return ""
        return {
            "agents": lambda: json.dumps(self.agents),
            "inspect": lambda: json.dumps({"clients": [{"window": "3", "kind": "window"}]}),
            "ls": lambda: json.dumps({"sessions": [{"tabs": [{"blocks": self.blocks}]}]}),
            "capture": lambda: self.screen,
            "focus": lambda: "",
        }[argv[1]]()


class AgentBoardTest(unittest.TestCase):
    def test_groups_names_and_icons(self):
        tern = FakeTern(
            agent(1, "waiting_input", program="codex", cwd="/Volumes/x/webmail", host=1),
            agent(2, "working", program="tern", running={"line": "tern acp --resume claude:1"}, cwd="/home/me"),
            agent(3, "working", program="python3", at_prompt=False, model=None, running=None),
            agent(4, "exited"),
        )
        board = AgentBoard(tern).summary()
        self.assertEqual(board["waiting"], {"count": 1, "items": [
            {"id": "a_1", "title": "Việc 1", "where": "webmail · Mac", "icon": "openai", "age": ""}]})
        self.assertEqual([(i["id"], i["where"], i["icon"]) for i in board["working"]["items"]], [("a_2", "PC", "claude")])
        self.assertEqual(board["done"], {"count": 0, "items": []})

    def test_at_most_three_with_new_results_first(self):
        tern = FakeTern(*(agent(n, "idle", alert=n == 5) for n in range(1, 6)))
        done = AgentBoard(tern).summary()["done"]
        self.assertEqual((done["count"], [i["id"] for i in done["items"]]), (5, ["a_5", "a_1", "a_2"]))

    def test_age_counts_from_the_change_of_group(self):
        now = [1000.0]
        tern = FakeTern(agent(1, "working"), agent(2, "idle"))
        board = AgentBoard(tern, clock=lambda: now[0])
        self.assertEqual(board.summary()["working"]["items"][0]["age"], "")
        tern.agents[0]["state"] = "idle"
        done = board.summary()["done"]["items"]
        self.assertEqual([(i["id"], i["age"]) for i in done], [("a_1", "vừa xong"), ("a_2", "")])
        for seconds, age in ((250, "4 phút"), (7300, "2 giờ"), (90000, "1 ngày")):
            now[0] = 1000.0 + seconds
            self.assertEqual(board.summary()["done"]["items"][0]["age"], age)

    def test_opencode_state_comes_from_its_screen(self):
        tern = FakeTern()
        tern.blocks = [
            {"id": 7, "title": "OC | Sửa lỗi", "cwd": "/home/me/web", "exited": None},
            {"id": 8, "title": "me@pc:~", "cwd": "/home/me", "exited": None},
        ]
        board = AgentBoard(tern)
        self.assertEqual(board.summary()["done"]["items"][0]["title"], "Sửa lỗi")
        tern.screen = "⬝⬝ esc interrupt"
        self.assertEqual(board.summary()["working"]["count"], 1)

    def test_open_only_selects_a_live_agent(self):
        tern = FakeTern(agent(1, "idle"))
        board = AgentBoard(tern)
        self.assertFalse(board.open("a_2"))
        self.assertNotIn(RAISE_WINDOW, tern.calls)
        self.assertTrue(board.open("a_1"))
        self.assertEqual(tern.calls[-2][1:], ["focus", "--window", "3", "1"])
        self.assertEqual(tern.calls[-1], RAISE_WINDOW)
        self.assertIsNone(AGENT_ID.fullmatch("a_1; ls"))


if __name__ == "__main__":
    unittest.main()
