"""The button editor: a local web page that only this PC can open.

A button can hold any command, so this server never listens on the network. The
Host and Origin checks stop other web sites from reaching it through the browser."""

from __future__ import annotations

import json
import logging
import secrets
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

import buttons

PAGE = Path(__file__).resolve().parent / "editor.html"
MAX_BODY = 256 * 1024


class EditorServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, port: int, store: buttons.ButtonStore, apps=buttons.list_apps) -> None:
        self.store, self.apps = store, apps
        super().__init__(("127.0.0.1", port), EditorHandler)
        port = self.server_address[1]
        self.hosts = {f"127.0.0.1:{port}", f"localhost:{port}"}


class EditorHandler(BaseHTTPRequestHandler):
    server_version = "KindleDeckEditor"
    sys_version = ""
    timeout = 5.0

    def log_message(self, fmt: str, *args: Any) -> None:
        logging.getLogger("kindle_deck").debug("editor " + fmt, *args)

    def _send(self, status: int, body: bytes, content_type: str, policy: str = "default-src 'none'",
              cache: str = "no-store") -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", cache)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Security-Policy", policy + "; frame-ancestors 'none'")
        self.end_headers()
        self.wfile.write(body)

    def _json(self, status: int, payload: Any) -> None:
        body = json.dumps(payload, ensure_ascii=False).encode()
        self._send(status, body, "application/json; charset=utf-8")

    def _local(self) -> bool:
        if self.headers.get("Host") in self.server.hosts:
            return True
        self._json(403, {"error": "Chỉ mở được trên máy tính này"})
        return False

    def do_GET(self) -> None:
        if not self._local():
            return
        if self.path == "/":
            nonce = secrets.token_urlsafe(16)
            page = PAGE.read_text("utf-8").replace("{{nonce}}", nonce).encode()
            self._send(200, page, "text/html; charset=utf-8", (
                f"default-src 'none'; script-src 'nonce-{nonce}'; style-src 'nonce-{nonce}'; "
                "img-src 'self'; connect-src 'self'; base-uri 'none'; form-action 'none'"
            ))
        elif self.path == "/api/config":
            self._json(200, {
                "buttons": self.server.store.load(),
                "layouts": buttons.LAYOUTS,
                "kindle": self.server.store.kindle(),
                "defaults": buttons.DEFAULTS,
                "builtins": [
                    {"value": key, "label": label, "icon": icon}
                    for key, (label, icon) in buttons.BUILTINS.items()
                ],
                "apps": self.server.apps(),
                "icons": buttons.ICON_LIST,
                "max_label": buttons.MAX_LABEL,
            })
        elif self.path == "/api/kindle":
            self._json(200, self.server.store.kindle())
        elif self.path.startswith("/icons/") and self.path[7:-4] in buttons.ICONS and self.path.endswith(".svg"):
            self._send(200, (buttons.ICON_DIR / self.path[7:]).read_bytes(), "image/svg+xml",
                       cache="max-age=3600")
        else:
            self._json(404, {"error": "Không tìm thấy"})

    def do_PUT(self) -> None:
        if not self._local():
            return
        if self.headers.get("Origin") not in {f"http://{host}" for host in self.server.hosts}:
            self._json(403, {"error": "Nguồn không hợp lệ"})
            return
        if self.path not in ("/api/buttons", "/api/show"):
            self._json(404, {"error": "Không tìm thấy"})
            return
        length = self.headers.get("Content-Length", "")
        if not (length.isascii() and length.isdigit()) or int(length) > MAX_BODY:
            self._json(400, {"error": "Dữ liệu không hợp lệ"})
            return
        try:
            body = json.loads(self.rfile.read(int(length)))
            if self.path == "/api/show":
                self.server.store.show(body)
                self._json(200, self.server.store.kindle())
                return
            saved = self.server.store.save(body)
        except buttons.InvalidButton as exc:
            self._json(400, {"error": str(exc), "index": exc.index, "layout": exc.layout})
        except ValueError:
            self._json(400, {"error": "Dữ liệu không hợp lệ"})
        except OSError as exc:
            logging.getLogger("kindle_deck").info("editor save error: %s", type(exc).__name__)
            self._json(500, {"error": "Không ghi được file cấu hình"})
        else:
            self._json(200, {"buttons": saved})
