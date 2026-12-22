"""The app in a browser: `web` exports it and packs it for wsd to carry,
`web-test` uses it in Chromium."""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
import subprocess
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from .core import BUILD, ROOT, SERVER, free_port, link_tree, tool_cache
from .export import cmd_export
from .server import build_loadbot, build_wsd, start_wsd
from .version import app_version

EXPORT = ROOT / "export" / "web"
PACKED = SERVER / "internal" / "webapp" / "app"  # what wsd builds embed
TYPES = {".js": "text/javascript; charset=utf-8", ".wasm": "application/wasm", ".so": "application/wasm",
         ".pck": "application/octet-stream", ".png": "image/png"}


def cmd_web(release: bool, skip_native: bool) -> None:
    cmd_export("web", release, skip_native)
    total = pack(EXPORT, PACKED, app_version())
    print(f"{PACKED.relative_to(ROOT)}: a first visit downloads {total / 1e6:.1f} MB; build wsd to serve it")


def pack(export: Path, into: Path, app: str) -> int:
    """Writes the exported app into the folder wsd embeds: each file that
    shrinks as Brotli, and pack.json with their types, sizes and hashes and the
    engine's settings. wsd has a page of its own, so Godot's stays out. Returns
    the bytes a first visit downloads."""
    config = re.search(r"^const GODOT_CONFIG = (\{.*\});$", (export / "index.html").read_text(encoding="utf-8"), re.M)
    if not config:
        sys.exit(f"{export / 'index.html'} has no GODOT_CONFIG: did Godot's export page change?")
    for old in into.iterdir():
        if old.name != ".gitignore":
            old.unlink()
    names = sorted(f.name for f in export.iterdir() if f.name not in ("index.html", "index.png"))
    with ThreadPoolExecutor() as pool:
        packed = dict(zip(names, pool.map(lambda n: _squeeze((export / n).read_bytes()), names)))
    files, total = {}, 0
    for name, (sha, size, small) in packed.items():
        brotli = len(small) < 0.9 * size
        body = small if brotli else (export / name).read_bytes()
        (into / (name + ".br" if brotli else name)).write_bytes(body)
        files[name] = {"type": TYPES[Path(name).suffix], "size": size, "sha256": sha, "brotli": brotli}
        total += len(body)
    (into / "pack.json").write_text(json.dumps(
        {"version": app, "config": json.loads(config[1]), "files": files}, indent=1) + "\n", encoding="utf-8")
    return total


def _squeeze(body: bytes) -> tuple[str, int, bytes]:
    """The file's hash, size and best Brotli form. The engine takes two minutes
    and changes only with Godot, so results are kept between builds."""
    try:
        import brotli
    except ImportError:
        sys.exit("web needs brotli: pip install -r tools/requirements-web.txt")
    sha = hashlib.sha256(body).hexdigest()
    kept = tool_cache("brotli") / sha
    if not kept.exists():
        kept.parent.mkdir(parents=True, exist_ok=True)
        part = kept.with_suffix(".part")
        part.write_bytes(brotli.compress(body, quality=11, lgwin=24))
        part.replace(kept)
    return sha, len(body), kept.read_bytes()


def packed_version() -> str:
    """The version of the app that wsd builds now carry, "" without one."""
    f = PACKED / "pack.json"
    return json.loads(f.read_text(encoding="utf-8"))["version"] if f.exists() else ""


def cmd_web_test(out: Path) -> None:
    """Follows a shared link in Chromium: the plaza's page, Play in this
    browser, saying who is visiting, a bot in the room, walking and chat; a
    second visit as the same person, with a portal on the same server and the
    browser's Back and Forward, and one to another server; the person the app
    hands over to a browser; and a browser that keeps nothing. Fails on any error in the console; pictures and the console go to
    `out`. Builds a wsd with the packed app (build.py web)."""
    try:
        import nacl  # noqa: F401
        import playwright  # noqa: F401
    except ImportError:
        sys.exit("web-test needs playwright and pynacl: pip install -r tools/requirements-admin.txt, and a Chrome or Chromium "
                 "(WEBSPACE_CHROME, or python -m playwright install chromium)")
    from . import web_smoke
    if not packed_version():
        sys.exit("web-test needs the packed app: python tools/build.py web --release")
    plaza = ROOT / "samples" / "plaza"
    if not (plaza / "scene.glb").exists():
        sys.exit("samples/plaza is not generated: run python tools/build.py assets")
    wsd, loadbot = build_wsd(), build_loadbot()  # not WSD_BIN: this one has to carry the app just packed
    shutil.rmtree(out, ignore_errors=True)
    out.mkdir(parents=True)
    work = BUILD / "web-test"
    shutil.rmtree(work, ignore_errors=True)
    link_tree(plaza, work / "spaces" / "plaza")
    link_tree(plaza, work / "spaces" / "picnic")  # behind the plaza's picnic door
    here, there = (f"127.0.0.1:{free_port()}" for _ in range(2))
    token = "web-test-token-0123456789"
    config = work / "wsd.toml"
    # The plaza's gallery is on another server, as the hosted samples' city is.
    config.write_text(f'listen = "{here}"\ndata_dir = {json.dumps(str(work / "spaces"))}\n'
                      f"[admin]\ntoken = {json.dumps(token)}\n"
                      f'[[redirect]]\npath = "/gallery"\nto = "http://{there}/plaza"\n')

    direct = urllib.request.build_opener(urllib.request.ProxyHandler({}))  # never through a proxy

    def room() -> dict:
        """The plaza's room as wsd's admin page has it: who is there, and the chat."""
        ask = urllib.request.Request(f"http://{here}/admin/api/rooms",
                                     headers={"Authorization": f"Bearer {token}"})
        rooms = json.load(direct.open(ask, timeout=5))
        # A space someone just left keeps its empty room for a while.
        return next((r for r in rooms if r["space"] == "/plaza"), {"users": [], "chat": []})

    with open(out / "wsd.log", "wb") as log, open(out / "bot.log", "wb") as bot_log:
        server = start_wsd([wsd, "serve", "--config", config], f"http://{here}", log)
        other = start_wsd([wsd, "serve", "--dir", work / "spaces", "--listen", there], f"http://{there}", log)
        bot = subprocess.Popen([str(loadbot), "-url", f"http://{here}/plaza", "-n", "1", "-ramp", "0s",
                                "-d", "20m", "-area", "4"], stdout=bot_log, stderr=subprocess.STDOUT)
        try:
            problems = web_smoke.run(f"http://{here}", f"http://{there}", out, room)
        finally:
            for p in (bot, server, other):
                p.kill()
                p.wait()
    if problems:
        console = (out / "console.log").read_text(encoding="utf-8").splitlines()
        print("\n".join(["the console ends with:", *console[-40:], "", *problems]))
        sys.exit(f"web-test: {len(problems)} problems (pictures and console in {out})")
    print(f"web-test: the plaza works in Chromium (pictures in {out})")


def add_commands(sub: argparse._SubParsersAction) -> None:
    p = sub.add_parser("web", help="build the app for browsers (export/web) and pack it for the next wsd build")
    p.add_argument("--release", action="store_true")
    p.add_argument("--skip-native", action="store_true", help="use the library already in client/bin")
    p.set_defaults(run=lambda a: cmd_web(a.release, a.skip_native))

    p = sub.add_parser("web-test", help="play the plaza from a shared link in Chromium: walk, chat, meet a bot, take a portal, come back")
    p.add_argument("--out", type=Path, default=ROOT / "export" / "web-test", help="where pictures and logs go")
    p.set_defaults(run=lambda a: cmd_web_test(a.out))
