"""The coding agents that run in Tern (a terminal), for the "Bảng agent" layout.

Only the title, folder, kind and state leave this module, never what an agent wrote."""

from __future__ import annotations

import json
import os
import re
import shutil
import time
from typing import Any

TERN = shutil.which("tern") or os.path.expanduser("~/.local/bin/tern")
RAISE_WINDOW = ["hyprctl", "dispatch", 'hl.dsp.focus({ window = "class:so.stencil.tern" })']
AGENT_ID = re.compile(r"a_[0-9]{1,30}")
GROUPS = {"waiting_input": "waiting", "working": "working", "idle": "done"}
MAX_ITEMS = 3
MAX_TITLE = 80


def _where(cwd: str, host: int) -> str:
    mac = cwd.startswith(("/Users/", "/Volumes/"))
    machine = "Mac" if mac else "PC" if host == 0 else "Máy khác"
    folder = "" if re.fullmatch(r"/(home|Users)/[^/]+/?|/?", cwd) else os.path.basename(cwd.rstrip("/"))
    return f"{folder} · {machine}" if folder else machine


def _icon(command: str) -> str:
    if "codex" in command:
        return "openai"
    return "claude" if re.search(r"claude|\bcct?\b", command) else "robot"


def _age(seconds: float) -> str:
    minutes = int(seconds // 60)
    if minutes < 1:
        return "vừa xong"
    if minutes < 60:
        return f"{minutes} phút"
    return f"{minutes // 60} giờ" if minutes < 1440 else f"{minutes // 1440} ngày"


class AgentBoard:
    def __init__(self, runner, clock=time.monotonic) -> None:
        self.runner, self.clock = runner, clock
        # pane: (group, when it entered the group, or None if that was before the first look)
        self._since: dict[int, tuple[str, float | None]] = {}
        self._looked = False

    def _tern(self, *args: str) -> str:
        return self.runner.run([TERN, *args])

    def _agents(self) -> list[dict[str, Any]]:
        found = []
        for agent in json.loads(self._tern("agents", "--all-windows", "--json")):
            group = GROUPS.get(agent["state"])
            # Tern also lists dashboards that an agent started: they have no prompt and no model.
            if group is None or not (agent["at_prompt"] or agent["model"]):
                continue
            running = agent.get("running") or {}
            found.append({
                "pane": agent["pane"], "window": agent["window"], "group": group, "title": agent["title"],
                "where": _where(agent["cwd"] or "", agent["host"]), "alert": bool(agent["alert"]),
                "icon": _icon(f"{agent['program']} {running.get('line') or ''}"),
            })
        return found + self._opencode({agent["pane"] for agent in found})

    def _opencode(self, known: set[int]) -> list[dict[str, Any]]:
        """Tern does not report OpenCode as an agent, so its title and its screen tell the state."""
        found = []
        clients = json.loads(self._tern("inspect", "--json"))["clients"]
        for window in sorted({client["window"] for client in clients if client["kind"] == "window"}):
            try:
                sessions = json.loads(self._tern("ls", "--window", window, "--json"))["sessions"]
                for block in (b for s in sessions for tab in s["tabs"] for b in tab["blocks"]):
                    title = block["title"] or ""
                    if not title.startswith("OC |") or block["id"] in known or block["exited"] is not None:
                        continue
                    screen = self._tern("capture", str(block["id"]), "--window", window, "--surfaces")
                    known.add(block["id"])
                    found.append({
                        "pane": block["id"], "window": window, "title": title[4:].strip(), "icon": "robot",
                        "group": "working" if "esc interrupt" in screen else "done",
                        "where": _where(block["cwd"] or "", 0), "alert": False,
                    })
            except Exception:  # one window that does not answer must not hide the others
                continue
        return found

    def summary(self) -> dict[str, Any]:
        """Raises if Tern does not answer."""
        agents, now = self._agents(), self.clock()
        since = {}
        for agent in agents:
            before = self._since.get(agent["pane"])
            if before and before[0] == agent["group"]:
                since[agent["pane"]] = before
            else:
                since[agent["pane"]] = (agent["group"], now if self._looked else None)
        self._since, self._looked = since, True

        def order(agent):
            entered = since[agent["pane"]][1]
            return not agent["alert"], entered is None, -(entered or 0)

        result = {}
        for group in GROUPS.values():
            members = sorted((a for a in agents if a["group"] == group), key=order)
            result[group] = {"count": len(members), "items": [
                {
                    "id": f"a_{a['pane']}", "title": (a["title"] or "Chưa có tên")[:MAX_TITLE],
                    "where": a["where"], "icon": a["icon"],
                    "age": "" if since[a["pane"]][1] is None else _age(now - since[a["pane"]][1]),
                }
                for a in members[:MAX_ITEMS]
            ]}
        return result

    def open(self, agent_id: str) -> bool:
        """Show the agent on the PC. False if it is gone. The id only selects from the live list."""
        agent = next((a for a in self._agents() if f"a_{a['pane']}" == agent_id), None)
        if agent is None:
            return False
        self._tern("focus", "--window", agent["window"], str(agent["pane"]))
        self.runner.run(RAISE_WINDOW)
        return True
