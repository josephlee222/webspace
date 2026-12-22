"""The app in a browser: `web` exports it, `web-test` uses it in Chromium."""

from __future__ import annotations

import argparse
import functools
import http.server
import json
import os
import shutil
import socket
import subprocess
import sys
import threading
import urllib.request
from pathlib import Path

from .core import BUILD, ROOT, free_port, link_tree
from .export import EXPORTS, cmd_export
from .server import build_loadbot, start_wsd, wsd_bin

EXPORT = ROOT / "export" / "web"
PAGE = "/_play/"


def cmd_web(release: bool, skip_native: bool) -> None:
    cmd_export("web", release, skip_native)
    size = sum(f.stat().st_size for f in EXPORT.iterdir())
    print(f"{EXPORT.relative_to(ROOT)}: {size / 1e6:.1f} MB before compression")


class _Site(http.server.SimpleHTTPRequestHandler):
    """The exported page under /_play/, and everything else from wsd, so that
    both are one site as they are for people."""

    protocol_version = "HTTP/1.1"
    extensions_map = http.server.SimpleHTTPRequestHandler.extensions_map | {
        ".wasm": "application/wasm", ".so": "application/wasm", ".pck": "application/octet-stream"}

    def __init__(self, *args, wsd_port: int, **kwargs) -> None:
        self.wsd_port = wsd_port
        super().__init__(*args, directory=str(EXPORT), **kwargs)

    def translate_path(self, path: str) -> str:
        return super().translate_path(path.removeprefix(PAGE.rstrip("/")))

    def end_headers(self) -> None:
        # Threads need shared memory, which browsers give only to isolated pages.
        self.send_header("Cross-Origin-Opener-Policy", "same-origin")
        self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
        super().end_headers()

    def do_GET(self) -> None:
        if self.path.startswith(PAGE):
            super().do_GET()
        else:
            self._wsd()

    def do_POST(self) -> None:
        self._wsd()

    def _wsd(self) -> None:
        """Hands this request to wsd and the bytes back and forth until either
        side hangs up; a room's WebSocket goes through the same way."""
        socket_wanted = self.headers.get("Upgrade")
        with socket.create_connection(("127.0.0.1", self.wsd_port)) as up:
            head = [self.requestline]
            head += [f"{k}: {v}" for k, v in self.headers.items() if socket_wanted or k.lower() != "connection"]
            if not socket_wanted:
                head.append("Connection: close")
            up.sendall(("\r\n".join(head) + "\r\n\r\n").encode("latin-1"))
            up.sendall(self.rfile.read(int(self.headers.get("Content-Length") or 0)))
            back = threading.Thread(target=self._pour, args=(up, self.connection), daemon=True)
            back.start()
            if socket_wanted:
                self._pour(self.connection, up)
            back.join()
        self.close_connection = True

    @staticmethod
    def _pour(source: socket.socket, sink: socket.socket) -> None:
        try:
            while data := source.recv(65536):
                sink.sendall(data)
            sink.shutdown(socket.SHUT_WR)
        except OSError:
            pass  # either side went away

    def log_message(self, *_args) -> None:
        pass


def cmd_web_test(out: Path) -> None:
    """Opens the plaza in Chromium with a bot in it, walks, chats, comes back
    after a reload as the same person, and opens it in a browser that keeps
    nothing. Fails on any error in the console; pictures and the console go
    to `out`. Needs an export (build.py web)."""
    try:
        import playwright  # noqa: F401
    except ImportError:
        sys.exit("web-test needs playwright: pip install -r tools/requirements-admin.txt, and a Chrome or Chromium "
                 "(WEBSPACE_CHROME, or python -m playwright install chromium)")
    from . import web_smoke
    if not (EXPORT / "index.html").exists():
        sys.exit("web-test needs an exported app: python tools/build.py web --release")
    plaza = ROOT / "samples" / "plaza"
    if not (plaza / "scene.glb").exists():
        sys.exit("samples/plaza is not generated: run python tools/build.py assets")
    wsd, loadbot = wsd_bin(), build_loadbot()
    shutil.rmtree(out, ignore_errors=True)
    out.mkdir(parents=True)
    work = BUILD / "web-test"
    shutil.rmtree(work, ignore_errors=True)
    link_tree(plaza, work / "spaces" / "plaza")
    port, wsd_port = free_port(), free_port()
    token = "web-test-token-0123456789"
    config = work / "wsd.toml"
    config.write_text(f'listen = "127.0.0.1:{wsd_port}"\ndata_dir = {json.dumps(str(work / "spaces"))}\n'
                      f"[admin]\ntoken = {json.dumps(token)}\n")
    site = http.server.ThreadingHTTPServer(("127.0.0.1", port), functools.partial(_Site, wsd_port=wsd_port))
    threading.Thread(target=site.serve_forever, daemon=True).start()

    direct = urllib.request.build_opener(urllib.request.ProxyHandler({}))  # never through a proxy

    def room() -> dict:
        """The plaza's room as wsd's admin page has it: who is there, and the chat."""
        ask = urllib.request.Request(f"http://127.0.0.1:{wsd_port}/admin/api/rooms",
                                     headers={"Authorization": f"Bearer {token}"})
        rooms = json.load(direct.open(ask, timeout=5))
        return next(iter(rooms), {"users": [], "chat": []})

    with open(out / "wsd.log", "wb") as log, open(out / "bot.log", "wb") as bot_log:
        server = start_wsd([wsd, "serve", "--config", config], f"http://127.0.0.1:{wsd_port}", log)
        bot = subprocess.Popen([str(loadbot), "-url", f"http://127.0.0.1:{wsd_port}/plaza", "-n", "1", "-ramp", "0s",
                                "-d", "20m", "-area", "4"], stdout=bot_log, stderr=subprocess.STDOUT)
        try:
            problems = web_smoke.run(f"http://127.0.0.1:{port}", PAGE, out, room)
        finally:
            bot.kill()
            server.kill()
            bot.wait()
            server.wait()
            site.shutdown()
    if problems:
        console = (out / "console.log").read_text(encoding="utf-8").splitlines()
        print("\n".join(["the console ends with:", *console[-40:], "", *problems]))
        sys.exit(f"web-test: {len(problems)} problems (pictures and console in {out})")
    print(f"web-test: the plaza works in Chromium (pictures in {out})")


def add_commands(sub: argparse._SubParsersAction) -> None:
    p = sub.add_parser("web", help="build the app for browsers into export/web")
    p.add_argument("--release", action="store_true")
    p.add_argument("--skip-native", action="store_true", help="use the library already in client/bin")
    p.set_defaults(run=lambda a: cmd_web(a.release, a.skip_native))

    p = sub.add_parser("web-test", help="open the exported web app in Chromium: walk, chat, meet a bot, come back")
    p.add_argument("--out", type=Path, default=ROOT / "export" / "web-test", help="where pictures and logs go")
    p.set_defaults(run=lambda a: cmd_web_test(a.out))
