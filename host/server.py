#!/usr/bin/env python3
"""Kindle Deck host service: state summary and a tiny whitelisted action deck."""

from __future__ import annotations

import argparse
import hmac
import ipaddress
import json
import logging
import os
import re
import signal
import stat
import subprocess
import sys
import threading
import time
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any
from urllib.parse import parse_qs, urlsplit

import buttons
from agents import AGENT_ID, AgentBoard
from editor import EditorServer
from weather import WEEKDAYS as SHORT_WEEKDAYS, WeatherCache

BIND_HOST = "127.0.0.1"
DEFAULT_PORT = 8770
COMMAND_TIMEOUT = 5.0
CLIENT_TIMEOUT = 5.0
MAX_BODY_BYTES = 256
TOKEN_RE = re.compile(r"[A-Za-z0-9_-]{32,128}")
AUTH_ERROR = "Sai mã truy cập"

PLAYER_SLOT = "{player}"
MPRIS_NAME_RE = re.compile(r"org\.mpris\.MediaPlayer2\.[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*")

COMMANDS: dict[str, list[str]] = {
    **{
        name: [
            "busctl", "--user", "call", PLAYER_SLOT,
            "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", method,
        ]
        for name, method in (
            ("play_pause", "PlayPause"), ("next_track", "Next"), ("previous_track", "Previous")
        )
    },
    "volume_down": ["omarchy-audio-output-volume", "lower"],
    "volume_up": ["omarchy-audio-output-volume", "raise"],
    "mic_mute": ["omarchy-audio-input-mute"],
    **{
        f"workspace_{n}": ["hyprctl", "dispatch", f'hl.dsp.focus({{ workspace = "{n}" }})']
        for n in range(1, 11)
    },
    "terminal": ["omarchy", "launch", "terminal"],
    "browser": ["omarchy", "launch", "browser"],
    "screenshot": ["omarchy", "capture", "screenshot", "fullscreen", "save"],
    "lock": ["omarchy", "system", "lock"],
}
DETACHED_IDS = frozenset({"terminal", "browser"})

WEEKDAYS = ("Thứ Hai", "Thứ Ba", "Thứ Tư", "Thứ Năm", "Thứ Sáu", "Thứ Bảy", "Chủ Nhật")


class UnknownButton(Exception):
    pass


class CommandFailed(Exception):
    pass


class CommandTimeout(Exception):
    pass


class Runner:
    """Run one whitelisted argv with no shell and a hard timeout."""

    def __init__(self, timeout: float = COMMAND_TIMEOUT) -> None:
        self.timeout = timeout

    def run(self, argv: list[str], *, detached: bool = False) -> str:
        if detached:
            try:
                subprocess.Popen(
                    argv,
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    shell=False,
                    close_fds=True,
                    start_new_session=True,
                )
            except OSError as exc:
                raise CommandFailed(str(exc)) from exc
            return ""
        try:
            completed = subprocess.run(
                argv,
                stdin=subprocess.DEVNULL,
                capture_output=True,
                text=True,
                errors="replace",
                timeout=self.timeout,
                check=False,
                shell=False,
                close_fds=True,
            )
        except subprocess.TimeoutExpired as exc:
            raise CommandTimeout(str(exc)) from exc
        except OSError as exc:
            raise CommandFailed(str(exc)) from exc
        if completed.returncode != 0:
            raise CommandFailed(f"exit {completed.returncode}")
        return completed.stdout


def parse_token(raw: str | None) -> str:
    if not isinstance(raw, str):
        raise ValueError("token is required")
    token = raw.strip()
    if not TOKEN_RE.fullmatch(token):
        raise ValueError("token must be 32-128 characters of [A-Za-z0-9_-]")
    return token


def load_token_file(path: str | None) -> str:
    if not isinstance(path, str) or not path.strip():
        raise ValueError("KINDLE_DECK_TOKEN_FILE is required")
    try:
        info = os.stat(path)
    except OSError as exc:
        raise ValueError("token file is missing or unreadable") from exc
    if not stat.S_ISREG(info.st_mode):
        raise ValueError("token file must be a regular file")
    if info.st_mode & 0o077:
        raise ValueError("token file must not be accessible by group or others")
    try:
        with open(path, "r", encoding="utf-8") as handle:
            raw = handle.read()
    except (OSError, UnicodeDecodeError) as exc:
        raise ValueError("token file is unreadable") from exc
    return parse_token(raw)


def parse_bind_address(raw: str | None) -> str:
    if raw is None:
        return BIND_HOST
    value = raw.strip()
    if not value:
        raise ValueError("--bind requires an IPv4 address")
    try:
        address = ipaddress.ip_address(value)
    except ValueError as exc:
        raise ValueError("--bind must be an IPv4 address") from exc
    if not isinstance(address, ipaddress.IPv4Address):
        raise ValueError("--bind must be an IPv4 address")
    if address.is_unspecified or str(address) == "0.0.0.0":
        raise ValueError("--bind must not be 0.0.0.0")
    if not (address.is_loopback or address.is_private):
        raise ValueError("--bind must be a loopback or private IPv4 address")
    return str(address)


def _clamp_percent(value: float) -> int:
    return max(0, min(100, int(round(value))))


def format_clock(now: datetime | None = None) -> tuple[str, str]:
    now = now or datetime.now()
    return now.strftime("%H:%M"), f"{WEEKDAYS[now.weekday()]}, {now.day:02d}/{now.month:02d}"


def _cpu_times(stat_path: str) -> tuple[int, int]:
    with open(stat_path, "r", encoding="ascii", errors="replace") as handle:
        for line in handle:
            if not line.startswith("cpu "):
                continue
            fields = line.split()[1:9]
            values = [int(field) for field in fields]
            if len(values) < 4:
                raise ValueError("short cpu line")
            idle = values[3] + (values[4] if len(values) > 4 else 0)
            return sum(values), idle
    raise ValueError("no cpu line")


def read_cpu_percent(
    stat_path: str = "/proc/stat",
    sleep=time.sleep,
    interval: float = 0.1,
) -> int | None:
    try:
        total1, idle1 = _cpu_times(stat_path)
        sleep(interval)
        total2, idle2 = _cpu_times(stat_path)
        delta_total = total2 - total1
        delta_idle = idle2 - idle1
        if delta_total <= 0:
            return None
        return _clamp_percent(100.0 * (delta_total - delta_idle) / delta_total)
    except (OSError, ValueError):
        return None


def read_ram_percent(meminfo_path: str = "/proc/meminfo") -> int | None:
    try:
        values: dict[str, int] = {}
        with open(meminfo_path, "r", encoding="ascii", errors="replace") as handle:
            for line in handle:
                key, sep, rest = line.partition(":")
                if sep and key in ("MemTotal", "MemAvailable"):
                    values[key] = int(rest.split()[0])
        total = values["MemTotal"]
        available = values["MemAvailable"]
        if total <= 0:
            return None
        return _clamp_percent(100.0 * (total - available) / total)
    except (OSError, ValueError, KeyError, IndexError):
        return None


def read_disk_percent(path: str = "/") -> int | None:
    try:
        stats = os.statvfs(path)
        total = stats.f_blocks * stats.f_frsize
        free = stats.f_bfree * stats.f_frsize
        if total <= 0:
            return None
        return _clamp_percent(100.0 * (total - free) / total)
    except (OSError, ValueError):
        return None


def list_mpris_players(runner: Runner) -> list[str]:
    output = runner.run(["busctl", "--user", "list", "--no-legend"])
    players: list[str] = []
    for line in output.splitlines():
        parts = line.split()
        if not parts:
            continue
        name = parts[0]
        if MPRIS_NAME_RE.fullmatch(name) and name not in players:
            players.append(name)
            if len(players) >= 32:
                break
    return players


def _mpris_property(runner: Runner, player: str, prop: str) -> Any:
    output = runner.run([
        "busctl", "--user", "--json=short", "get-property", player,
        "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", prop,
    ])
    try:
        payload = json.loads(output)
    except ValueError as exc:
        raise CommandFailed("bad mpris output") from exc
    if not isinstance(payload, dict) or "data" not in payload:
        raise CommandFailed("bad mpris output")
    return payload["data"]


def get_playback_status(runner: Runner, player: str) -> str:
    status = _mpris_property(runner, player, "PlaybackStatus")
    if not isinstance(status, str):
        raise CommandFailed("bad playback status")
    return status


def select_player(runner: Runner) -> str:
    players = list_mpris_players(runner)
    if not players:
        raise CommandFailed("no media player")
    for player in players:
        try:
            if get_playback_status(runner, player) == "Playing":
                return player
        except CommandFailed:
            continue
    return players[0]


def _variant_string(value: Any) -> str:
    while isinstance(value, dict) and "data" in value:
        value = value["data"]
    if isinstance(value, str):
        return value
    if isinstance(value, list):
        return ", ".join(item for item in value if isinstance(item, str))
    return ""


def read_media(runner: Runner) -> dict[str, Any] | None:
    try:
        player = select_player(runner)
        metadata = _mpris_property(runner, player, "Metadata")
        status = get_playback_status(runner, player)
    except (CommandFailed, CommandTimeout):
        return None
    if not isinstance(metadata, dict):
        return None
    title = _variant_string(metadata.get("xesam:title"))
    if not title:
        return None
    artist = _variant_string(metadata.get("xesam:artist"))
    return {"title": title, "artist": artist, "playing": status == "Playing"}


def build_state(
    runner: Runner,
    *,
    now: datetime | None = None,
    cpu=read_cpu_percent,
    ram=read_ram_percent,
    disk=read_disk_percent,
    weather=lambda: None,
    store: buttons.ButtonStore | None = None,
) -> dict[str, Any]:
    now = now or datetime.now()
    time_text, date_text = format_clock(now)
    current = weather()
    weather_text = None
    if current:
        weather_text = " · ".join(filter(None, (f"{current['temp']} °C", current["text"])))
    return {
        "time": time_text,
        "date": date_text,
        "date_short": f"{SHORT_WEEKDAYS[now.weekday()]}, {now:%d/%m}",
        "cpu": cpu(),
        "ram": ram(),
        "disk": disk(),
        "weather": weather_text,
        "weather_detail": current,
        "media": read_media(runner),
        "layouts": (store or buttons.ButtonStore()).for_kindle(),
    }


def perform_action(
    runner: Runner, button_id: str, store: buttons.ButtonStore | None = None
) -> None:
    template = COMMANDS.get(button_id)
    if template is None:
        button = (store or buttons.ButtonStore()).find(button_id)
        if button is None:
            raise UnknownButton(button_id)
        runner.run(buttons.custom_argv(button), detached=True)
        return
    argv = list(template)
    if PLAYER_SLOT in argv:
        player = select_player(runner)
        argv = [player if part == PLAYER_SLOT else part for part in argv]
    runner.run(argv, detached=button_id in DETACHED_IDS)


class DeckServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(
        self,
        port: int,
        token: str,
        *,
        bind_address: str = BIND_HOST,
        runner: Runner | None = None,
        state_reader=None,
        store: buttons.ButtonStore | None = None,
        logger: logging.Logger | None = None,
    ) -> None:
        self.token = parse_token(token)
        self.bind_address = parse_bind_address(bind_address)
        self.runner = runner or Runner()
        self.store = store or buttons.ButtonStore()
        self.agents = AgentBoard(runner or Runner(timeout=2.0))
        self.state_reader = state_reader or (lambda: build_state(self.runner, store=self.store))
        self.logger = logger or logging.getLogger("kindle_deck")
        super().__init__((self.bind_address, port), DeckHandler)


class DeckHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"
    server_version = "KindleDeck/1.0"
    sys_version = ""
    timeout = CLIENT_TIMEOUT

    def __getattr__(self, name: str):
        if name.startswith("do_"):
            return self._dispatch
        raise AttributeError(name)

    def do_GET(self) -> None:
        self._dispatch()

    def do_POST(self) -> None:
        self._dispatch()

    def log_message(self, fmt: str, *args: Any) -> None:
        self.server.logger.info("%s %s", self.address_string(), fmt % args)

    def _authorized(self) -> bool:
        values = self.headers.get_all("Authorization") or []
        if len(values) != 1:
            return False
        value = values[0].strip()
        expected = "Bearer " + self.server.token
        return hmac.compare_digest(value.encode("utf-8"), expected.encode("utf-8"))

    def _send_json(self, status: int, payload: dict[str, Any]) -> None:
        body = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        try:
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("Connection", "close")
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError, TimeoutError):
            pass
        finally:
            self.close_connection = True

    def _error(self, status: int, message: str) -> None:
        self._send_json(status, {"ok": False, "error": message})

    def _dispatch(self) -> None:
        try:
            if not self._authorized():
                self._error(401, AUTH_ERROR)
                return
            url = urlsplit(self.path)
            path = url.path
            if self.command == "GET" and path == "/state":
                self.server.store.mark_seen(parse_qs(url.query).get("layout", [None])[0])
                self._handle_state()
            elif self.command == "POST" and path == "/action":
                self._handle_action()
            elif path in ("/state", "/action"):
                self._error(405, "Sai phương thức")
            else:
                self._error(404, "Không tìm thấy")
        except (BrokenPipeError, ConnectionResetError, TimeoutError):
            self.close_connection = True

    def _handle_state(self) -> None:
        try:
            state = self.server.state_reader()
        except Exception as exc:  # state must stay responsive even if a source breaks
            self.server.logger.info("state error: %s", type(exc).__name__)
            self._error(500, "Lỗi máy chủ")
            return
        try:
            agents = self.server.agents.summary()
        except Exception as exc:  # Tern is not installed, not running, or answers in a new format
            self.server.logger.info("agents error: %s", type(exc).__name__)
            agents = None
        self._send_json(200, {**state, "agents": agents, "show_layout": self.server.store.wanted})

    def _handle_action(self) -> None:
        ctype = self.headers.get("Content-Type", "")
        if ctype.split(";", 1)[0].strip().lower() != "application/json":
            self._error(415, "Cần application/json")
            return
        if self.headers.get("Transfer-Encoding") is not None:
            self._error(400, "Dữ liệu không hợp lệ")
            return
        lengths = self.headers.get_all("Content-Length") or []
        if len(lengths) != 1:
            self._error(400, "Dữ liệu không hợp lệ")
            return
        raw_length = lengths[0].strip()
        if not re.fullmatch(r"[0-9]+", raw_length):
            self._error(400, "Dữ liệu không hợp lệ")
            return
        length = int(raw_length)
        if length > MAX_BODY_BYTES:
            self._error(413, "Yêu cầu quá lớn")
            return
        try:
            raw = self.rfile.read(length) if length else b""
        except (TimeoutError, OSError):
            self._error(400, "Dữ liệu không hợp lệ")
            return
        if len(raw) != length:
            self._error(400, "Dữ liệu không hợp lệ")
            return
        try:
            payload = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, ValueError):
            self._error(400, "Dữ liệu không hợp lệ")
            return
        if (
            not isinstance(payload, dict)
            or set(payload) != {"id"}
            or not isinstance(payload["id"], str)
        ):
            self._error(400, "Dữ liệu không hợp lệ")
            return
        button_id = payload["id"]
        try:
            if AGENT_ID.fullmatch(button_id):
                if not self.server.agents.open(button_id):
                    raise UnknownButton(button_id)
            else:
                perform_action(self.server.runner, button_id, self.server.store)
            self.server.logger.info("action %s", button_id)
        except UnknownButton:
            self._error(404, "Không rõ nút")
        except CommandTimeout:
            self._error(504, "Lệnh quá thời gian")
        except CommandFailed:
            self._error(502, "Lệnh thất bại")
        except Exception as exc:
            self.server.logger.info("action error: %s", type(exc).__name__)
            self._error(500, "Lỗi máy chủ")
        else:
            self._send_json(200, {"ok": True})


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Kindle Deck host service")
    parser.add_argument("--port", type=int, default=DEFAULT_PORT, help="listen port (default 8770)")
    parser.add_argument("--bind", default=BIND_HOST, help="listen IPv4 address (default 127.0.0.1)")
    parser.add_argument(
        "--editor-port", type=int, default=0,
        help="serve the button editor on 127.0.0.1 at this port (default: off)",
    )
    parser.add_argument("--weather", action="store_true", help="fetch the current weather online")
    args = parser.parse_args(argv)
    if not (0 <= args.port <= 65535 and 0 <= args.editor_port <= 65535):
        parser.error("port must be between 0 and 65535")

    try:
        bind_address = parse_bind_address(args.bind)
        token = load_token_file(os.environ.get("KINDLE_DECK_TOKEN_FILE"))
    except ValueError as exc:
        print(f"kindle-deck: {exc}", file=sys.stderr)
        return 2

    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(message)s",
        datefmt="%Y-%m-%d %H:%M:%S",
    )
    logger = logging.getLogger("kindle_deck")

    state_reader = None
    if args.weather:
        cache = WeatherCache()
        cache.start()
        state_reader = lambda: build_state(Runner(), weather=cache.current)

    try:
        server = DeckServer(
            args.port, token, bind_address=bind_address, state_reader=state_reader, logger=logger
        )
    except OSError as exc:
        print(f"kindle-deck: cannot listen on {bind_address}:{args.port}: {exc}", file=sys.stderr)
        return 1

    if args.editor_port:
        try:
            editor = EditorServer(args.editor_port, server.store)
        except OSError as exc:  # the deck still works without the editor
            logger.warning("no button editor on port %s: %s", args.editor_port, exc)
        else:
            threading.Thread(target=editor.serve_forever, name="editor", daemon=True).start()
            logger.info("button editor on http://127.0.0.1:%s", args.editor_port)

    def stop(signum, frame):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, stop)
    logger.info("listening on %s:%s", bind_address, server.server_address[1])
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
