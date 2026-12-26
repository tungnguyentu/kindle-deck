"""The user's button list: validation, storage and the command behind each button."""

from __future__ import annotations

import hashlib
import json
import os
import re
import shlex
import tempfile
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit

CONFIG_FILE = Path.home() / ".config/kindle-deck/buttons.json"
ICON_DIR = Path(__file__).resolve().parent.parent / "kindledeck.koplugin/icons"
ICONS = tuple(sorted(path.stem for path in ICON_DIR.glob("*.svg")))
MAX_BUTTONS = 10
MAX_LABEL = 40
MAX_VALUE = 500

# id: (label, icon)
BUILTINS: dict[str, tuple[str, str]] = {
    "play_pause": ("Phát/Dừng", "play_pause"),
    "next_track": ("Bài sau", "next"),
    "previous_track": ("Bài trước", "previous"),
    "volume_down": ("Giảm âm", "volume_down"),
    "volume_up": ("Tăng âm", "volume_up"),
    "mic_mute": ("Tắt mic", "mic_mute"),
    "terminal": ("Terminal", "terminal"),
    "browser": ("Trình duyệt", "browser"),
    "screenshot": ("Chụp màn hình", "screenshot"),
    "lock": ("Khóa máy", "lock"),
    **{
        f"workspace_{n}": (f"Workspace {n}", f"workspace_{n}" if n < 3 else "workspace")
        for n in range(1, 11)
    },
}
DEFAULT_IDS = (
    "play_pause", "volume_down", "volume_up", "mic_mute", "workspace_1",
    "workspace_2", "terminal", "browser", "screenshot", "lock",
)
DEFAULTS = [
    {"type": "builtin", "value": name, "label": BUILTINS[name][0], "icon": BUILTINS[name][1]}
    for name in DEFAULT_IDS
]
DESKTOP_ID = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_.@+-]*\.desktop")


class InvalidButton(ValueError):
    """The message is shown to the user. index is the position in the list, if known."""

    def __init__(self, message: str, index: int | None = None) -> None:
        super().__init__(message)
        self.index = index


def _text(value: Any, limit: int, name: str) -> str:
    if not isinstance(value, str) or not value.strip():
        raise InvalidButton(f"{name} đang trống")
    value = value.strip()
    if len(value) > limit:
        raise InvalidButton(f"{name} dài quá {limit} ký tự")
    if not value.isprintable():
        raise InvalidButton(f"{name} có ký tự không hợp lệ")
    return value


def split_command(value: str) -> list[str]:
    """Split like a shell does, but nothing is expanded except a leading ~."""
    try:
        argv = [os.path.expanduser(part) for part in shlex.split(value)]
    except ValueError as exc:
        raise InvalidButton("Lệnh thiếu dấu nháy đóng") from exc
    if not argv or not argv[0]:
        raise InvalidButton("Lệnh đang trống")
    return argv


def clean_button(raw: Any) -> dict[str, str]:
    if not isinstance(raw, dict):
        raise InvalidButton("Nút không hợp lệ")
    kind = raw.get("type")
    names = {"builtin": "Chức năng", "app": "Ứng dụng", "url": "Địa chỉ web", "command": "Lệnh"}
    if not isinstance(kind, str) or kind not in names:
        raise InvalidButton("Loại nút không hợp lệ")
    value = _text(raw.get("value"), MAX_VALUE, names[kind])
    if kind == "builtin" and value not in BUILTINS:
        raise InvalidButton("Không có chức năng này")
    if kind == "app" and not DESKTOP_ID.fullmatch(value):
        raise InvalidButton("Ứng dụng không hợp lệ")
    if kind == "url":
        try:
            parts = urlsplit(value)
            valid = parts.scheme in ("http", "https") and parts.hostname and " " not in value
        except ValueError:
            valid = False
        if not valid:
            raise InvalidButton("Địa chỉ web phải bắt đầu bằng http:// hoặc https://")
    if kind == "command":
        split_command(value)
    icon = raw.get("icon")
    if icon not in ICONS:
        raise InvalidButton("Hãy chọn một biểu tượng")
    return {"type": kind, "value": value, "label": _text(raw.get("label"), MAX_LABEL, "Tên nút"), "icon": icon}


def button_id(button: dict[str, str]) -> str:
    """The id follows from what the button does. A Kindle with an old list can
    therefore never start a different command: it gets "unknown button"."""
    if button["type"] == "builtin":
        return button["value"]
    digest = hashlib.sha256(f"{button['type']}\0{button['value']}".encode()).hexdigest()
    return "c_" + digest[:16]


def clean_buttons(raw: Any) -> list[dict[str, str]]:
    if not isinstance(raw, list):
        raise InvalidButton("Danh sách nút không hợp lệ")
    if len(raw) > MAX_BUTTONS:
        raise InvalidButton(f"Chỉ được tối đa {MAX_BUTTONS} nút")
    result, seen = [], set()
    for index, item in enumerate(raw):
        try:
            button = clean_button(item)
            if button_id(button) in seen:
                raise InvalidButton("Nút này trùng với một nút khác")
        except InvalidButton as exc:
            raise InvalidButton(str(exc), index) from exc
        seen.add(button_id(button))
        result.append(button)
    return result


def custom_argv(button: dict[str, str]) -> list[str]:
    value = button["value"]
    if button["type"] == "app":
        return ["uwsm-app", "--", value]
    if button["type"] == "url":
        return ["omarchy", "launch", "browser", value]
    return split_command(value)


class ButtonStore:
    """Reads the file on every use, so an edit by hand also takes effect."""

    def __init__(self, path: Path = CONFIG_FILE) -> None:
        self.path = path

    def load(self) -> list[dict[str, str]]:
        try:
            return clean_buttons(json.loads(self.path.read_text("utf-8")))
        except (OSError, ValueError):  # missing or broken file: the defaults still work
            return DEFAULTS

    def save(self, raw: Any) -> list[dict[str, str]]:
        buttons = clean_buttons(raw)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        # mkstemp creates the file with mode 0600: commands can hold private data.
        handle, temporary = tempfile.mkstemp(dir=self.path.parent, prefix=".buttons-")
        try:
            with os.fdopen(handle, "w", encoding="utf-8") as file:
                json.dump(buttons, file, ensure_ascii=False, indent=2)
            os.replace(temporary, self.path)
        except BaseException:
            os.unlink(temporary)
            raise
        return buttons

    def for_kindle(self) -> list[dict[str, str]]:
        return [
            {"id": button_id(b), "label": b["label"], "icon": b["icon"]} for b in self.load()
        ]

    def find(self, wanted: str) -> dict[str, str] | None:
        return next((b for b in self.load() if button_id(b) == wanted), None)


def list_apps(dirs: list[Path] | None = None) -> list[dict[str, str]]:
    """Installed desktop applications, sorted by name."""
    if dirs is None:
        home = os.environ.get("XDG_DATA_HOME") or str(Path.home() / ".local/share")
        system = os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share"
        dirs = [Path(p) / "applications" for p in [home, *system.split(":")] if p]
    found: dict[str, str | None] = {}
    for folder in dirs:
        for path in sorted(folder.rglob("*.desktop")):
            name = "-".join(path.relative_to(folder).parts)
            if name in found or not DESKTOP_ID.fullmatch(name):
                continue
            entry: dict[str, str] = {}
            section = ""
            try:
                for line in path.read_text("utf-8", "replace").splitlines():
                    if line.startswith("["):
                        section = line.strip()
                    elif section == "[Desktop Entry]" and "=" in line:
                        key, _, value = line.partition("=")
                        entry.setdefault(key.strip(), value.strip())
            except OSError:
                continue
            hidden = "true" in (entry.get("NoDisplay"), entry.get("Hidden"))
            shown = entry.get("Type") == "Application" and entry.get("Name") and not hidden
            found[name] = entry["Name"] if shown else None  # a hidden entry masks later folders
    apps = [{"value": value, "label": label} for value, label in found.items() if label]
    return sorted(apps, key=lambda app: app["label"].casefold())
