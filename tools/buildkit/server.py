"""wsd: build it, load tests, known vulnerabilities, the admin page."""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request
import zipfile
from pathlib import Path

from . import admin_smoke
from .core import BUILD, EXE, ROOT, SERVER, free_port, link_tree, make_executable, need, run, tool_cache
from .version import version

PEBBLE_VERSION = "v2.8.0"  # ACME test CA for server/internal/certs; keep in sync with VERSIONS.md
GOVULNCHECK_VERSION = "v1.11.0"  # keep in sync with VERSIONS.md
WSD_TARGETS = [(o, a) for o in ("linux", "windows", "darwin") for a in ("amd64", "arm64")]


def pebble() -> str | None:
    """Pebble, Let's Encrypt's test CA, for the ACME tests in server/internal/certs.
    Built from source with `go install` (pinned), so it works on every OS.
    Returns None (the test skips) when it cannot be built, e.g. offline."""
    if os.environ.get("PEBBLE"):
        return os.environ["PEBBLE"]
    cache = tool_cache(f"pebble-{PEBBLE_VERSION}")
    exe = cache / ("pebble" + EXE)
    if not exe.exists():
        env = {**os.environ, "GOBIN": str(cache), "GOWORK": "off"}
        r = subprocess.run(["go", "install", f"github.com/letsencrypt/pebble/v2/cmd/pebble@{PEBBLE_VERSION}"], env=env)
        if r.returncode != 0:
            print("warning: could not build pebble; the ACME test will be skipped")
            return None
    return str(exe)


def start_wsd(cmd: list, base: str, log, space: str = "plaza", env: dict | None = None) -> subprocess.Popen:
    """Starts a wsd and returns once it serves `space`."""
    p = subprocess.Popen([str(c) for c in cmd], stdout=log, stderr=subprocess.STDOUT, env={**os.environ, **(env or {})})
    direct = urllib.request.build_opener(urllib.request.ProxyHandler({}))  # never through a proxy
    for _ in range(100):
        if p.poll() is not None:
            sys.exit(f"{cmd[0]} stopped: see {log.name}")
        try:
            direct.open(f"{base}/{space}/space.json", timeout=1).read()
            return p
        except OSError:
            time.sleep(0.1)
    p.kill()
    sys.exit(f"{cmd[0]} did not answer on {base}")


def build_wsd(goos: str | None = None, goarch: str | None = None) -> Path:
    need("go")
    out = BUILD / "wsd"
    name = f"wsd-{goos}-{goarch}" if goos else "wsd"
    ext = ".exe" if (goos == "windows" or (goos is None and os.name == "nt")) else ""
    path = out / (name + ext)
    env = {"CGO_ENABLED": "0"}
    if goos:
        env |= {"GOOS": goos, "GOARCH": goarch}
    run("go", "build", "-trimpath", "-ldflags", f"-s -w -X main.version={version()}", "-o", path, "./cmd/wsd",
        cwd=ROOT / "server", env=env)
    if not goos:
        make_executable(path)
    return path


def wsd_bin() -> Path:
    """The wsd that builds voxel spaces and that tests run: WSD_BIN when set (CI builds it once and shares
    it between jobs), otherwise a fresh build for this machine."""
    given = os.environ.get("WSD_BIN")
    if not given:
        if not shutil.which("go"):
            sys.exit("wsd builds the voxel spaces and serves the tests: install Go, or set WSD_BIN to a wsd binary")
        return build_wsd()
    path = Path(given).resolve()
    make_executable(path)
    return path


def build_loadbot() -> Path:
    need("go")
    path = BUILD / "loadbot" / ("loadbot" + EXE)
    run("go", "build", "-trimpath", "-o", path, "./cmd/loadbot", cwd=SERVER)
    return path

LOADBOT = SERVER / "cmd" / "loadbot"


def load_tests() -> dict[str, Path]:
    return {p.stem: p for p in sorted((LOADBOT / "scenarios").glob("*.json"))}


def cmd_load(names: list[str], seconds: int | None) -> None:
    """Runs load tests one after the other: a wsd held to two cores serves
    the scenario's space and loadbot fails over its limits. Without names it
    lists them."""
    tests = load_tests()
    unknown = [n for n in names if n not in tests]
    if unknown or not names:
        for name, path in tests.items():
            print(f"{name:8} {json.loads(path.read_text(encoding='utf-8'))['about']}")
        if unknown:
            sys.exit(f"no load test named {', '.join(unknown)}")
        return
    wsd, loadbot = wsd_bin(), build_loadbot()
    failed = [n for n in names if not _load_test(n, json.loads(tests[n].read_text(encoding="utf-8")), wsd, loadbot, seconds)]
    if failed:
        sys.exit(f"load tests failed: {', '.join(failed)}")


def _load_test(name: str, test: dict, wsd: Path, loadbot: Path, seconds: int | None) -> bool:
    work = BUILD / "load" / name
    shutil.rmtree(work, ignore_errors=True)
    space = work / "spaces" / name  # alone in its data_dir
    link_tree(ROOT / test["space"], space)
    if not (space / "scene.glb").exists():
        if not test["space"].startswith("server/"):
            sys.exit(f"{test['space']} is not generated: run python tools/build.py assets")
        (space / "scene.glb").write_bytes(_tiny_glb())  # bots never download it
    port = free_port()
    base = f"http://127.0.0.1:{port}"
    server = test["server"]
    config = work / "wsd.toml"
    config.write_text(
        f'listen = "127.0.0.1:{port}"\ndata_dir = "spaces"\n[realtime]\nmax_conns_per_ip = 200\n'
        f'[[space]]\npath = "/{name}"\ndir = "{name}"\nmax_users = {server["max_users"]}\n'
        + ('[store]\npath = "logic.db"\n' if server.get("store") else "")
        + ('[avatars]\nenabled = true\nper_hour = 50\n' if server.get("avatars") else ""), encoding="utf-8")
    flags = {**test["bots"], **test["limits"]}
    if seconds:
        flags["d"] = f"{seconds}s"
    print(f"load test {name}: {test['about']}", flush=True)
    log_file = work / "wsd.log"
    with open(log_file, "wb") as log:
        p = start_wsd([wsd, "serve", "--config", config], base, log, space=name, env={"GOMAXPROCS": "2"})
        try:
            if sys.platform == "linux":
                flags["pid"] = p.pid
            else:
                print("the server's CPU is measured on Linux only")
                flags.pop("max-cores", None)
            args = [a for flag, value in flags.items() for a in (f"-{flag}", str(value))]
            report = subprocess.run([str(loadbot), "-url", f"{base}/{name}", *args], cwd=ROOT, stdout=subprocess.PIPE, text=True)
        finally:
            p.kill()
            p.wait()
    print(report.stdout, flush=True)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as f:
            f.write(f"**Load test: {name}**\n```\n{report.stdout}```\n")
    lines = log_file.read_text(encoding="utf-8", errors="replace").splitlines()
    warnings = [line for line in lines if "level=WARN" in line or "level=ERROR" in line]
    if warnings:
        print("the server logged problems:\n" + "\n".join(warnings[:20]))
    if report.returncode or warnings:
        print("\n".join(["the server's log ends with:", *lines[-50:]]))
        return False
    return True


def cmd_vulncheck() -> None:
    """Known vulnerabilities (vuln.go.dev) in what we ship: wsd and the load
    bot, built here, scanned as binaries. Binary mode reads the Go version
    and modules compiled in, so a build with an unpatched Go fails too."""
    need("go")
    tools = BUILD / "tools"
    run("go", "install", f"golang.org/x/vuln/cmd/govulncheck@{GOVULNCHECK_VERSION}", env={"GOBIN": str(tools)})
    scanner = tools / ("govulncheck" + EXE)
    for binary in (build_wsd(), build_loadbot()):
        run(scanner, "-mode=binary", binary)


def cmd_server(all_targets: bool) -> None:
    if all_targets:
        for goos, goarch in WSD_TARGETS:
            build_wsd(goos, goarch)
    else:
        build_wsd()


def cmd_admin_test(out: Path) -> None:
    """The admin page in Chromium (admin_smoke.py), on an
    empty and then a busy server (load bots in three spaces, one building
    on canvases, a report), at a
    desktop and a phone width. Fails on any console error, uncaught
    exception, failed request or sideways scroll; screenshots go to out."""
    need("go")
    try:
        import playwright  # noqa: F401
    except ImportError:
        sys.exit("admin-test needs playwright: pip install -r tools/requirements-admin.txt, then python -m playwright install chromium "
                 "(or set WEBSPACE_CHROME to a Chrome or Chromium binary)")
    wsd = wsd_bin()
    loadbot = build_loadbot()
    work = Path(tempfile.mkdtemp(prefix="wsd-admin-test-"))
    shutil.rmtree(out, ignore_errors=True)
    problems: list[str] = []
    try:
        data = work / "spaces"
        for src in sorted(p.parent for p in (ROOT / "samples").glob("*/space.json")):
            dst = data / src.name
            shutil.copytree(src, dst, ignore=shutil.ignore_patterns("*.vox", "*.py", "__pycache__", "*.md", "*.blend*"))
            # Ungenerated samples get a stand-in scene, except the city, which
            # stays broken so the page shows a broken space.
            if not (dst / "scene.glb").exists() and src.name != "city":
                (dst / "scene.glb").write_bytes(_tiny_glb())
        # A room with build canvases for the Builds tab (bots build there).
        buildroom = LOADBOT / "testdata" / "buildroom"
        shutil.copytree(buildroom, data / "buildroom")
        (data / "buildroom" / "scene.glb").write_bytes(_tiny_glb())
        token = "admin-test-token-0123456789"
        reports = work / "reports.jsonl"
        # A zipped voxel space folder for the Spaces tab's Upload source.
        source_zip = work / "starter-source.zip"
        with zipfile.ZipFile(source_zip, "w") as z:
            starter = ROOT / "samples" / "starter"
            for f in [starter / "voxspace.json", *sorted((starter / "voxels").glob("*.vox"))]:
                z.write(f, "starter/" + f.relative_to(starter).as_posix())
        port = free_port()
        base = f"http://127.0.0.1:{port}"
        config = work / "wsd.toml"
        config.write_text(
            f'listen = "127.0.0.1:{port}"\ndata_dir = {json.dumps(str(data))}\n'
            f"[admin]\ntoken = {json.dumps(token)}\n"
            f"[store]\npath = {json.dumps(str(work / 'logic.db'))}\n"
            f"[reports]\nfile = {json.dumps(str(reports))}\n"
            "[realtime]\nmax_conns_per_ip = 64\n"
            f"[creator]\nenabled = true\ndir = {json.dumps(str(work / 'creator'))}\n")
        with open(work / "wsd.log", "wb") as log:
            server = start_wsd([wsd, "serve", "--config", config], base, log)
            try:
                problems += admin_smoke.run(base, out, "empty", token, source_zip)
            finally:
                server.kill()
                server.wait()
        reports.write_text(json.dumps({
            "id": "r1", "at": "2026-12-20T08:30:00Z", "space": "/plaza", "instance": 1,
            "reporter": "A" * 43, "target": "B" * 43, "target_name": "Mosswick", "reason": "spam",
            "note": "Keeps posting links", "chat": [{"key": "B" * 43, "name": "Mosswick", "text": "buy coins", "at": "2026-12-20T08:29:00Z"}],
        }) + "\n")
        # Two people ask to remix the space the first run published.
        for space in (work / "creator" / "spaces").iterdir():
            (space / "remix.json").write_text(json.dumps({
                "who": "allowed", "name": "Ada",
                "asks": [{"key": "C" * 43, "name": "Ben", "message": "Can I make a snow version for our club?", "at": "2026-12-20T08:29:00Z"},
                         {"key": "D" * 43, "name": "Mia", "message": "", "at": "2026-12-20T08:30:00Z"}],
                "allowed": [{"key": "E" * 43, "name": "Leo", "at": "2026-12-14T08:00:00Z"}]}))
        with open(work / "wsd-busy.log", "wb") as log, open(work / "loadbot.log", "wb") as bot_log:
            server = start_wsd([wsd, "serve", "--config", config], base, log)
            plans = (("plaza", 6, []), ("farm", 3, []), ("buildroom", 3, ["-play", str(buildroom / "bots.json")]))
            bots = [subprocess.Popen([str(loadbot), "-url", f"{base}/{space}", "-n", str(n), "-ramp", "1s", "-d", "10m", *extra],
                                     stdout=bot_log, stderr=subprocess.STDOUT) for space, n, extra in plans]
            try:
                time.sleep(3)
                problems += admin_smoke.run(base, out, "busy", token)
            finally:
                for b in bots:
                    b.kill()
                server.kill()
                server.wait()
    finally:
        shutil.rmtree(work, ignore_errors=True)
    if problems:
        print("\n".join(problems))
        sys.exit(f"admin-test: {len(problems)} problems (screenshots in {out})")
    print(f"admin-test: every tab is clean at desktop and phone widths (screenshots in {out})")


def _tiny_glb() -> bytes:
    """A minimal valid GLB (an empty glTF 2.0 scene)."""
    js = json.dumps({"asset": {"version": "2.0"}}).encode()
    js += b" " * (-len(js) % 4)
    return b"glTF" + (2).to_bytes(4, "little") + (20 + len(js)).to_bytes(4, "little") + \
        len(js).to_bytes(4, "little") + (0x4E4F534A).to_bytes(4, "little") + js


def add_commands(sub: argparse._SubParsersAction) -> None:
    p = sub.add_parser("server", help="build wsd")
    p.add_argument("--all", action="store_true", help="all 6 OS/arch release binaries")
    p.set_defaults(run=lambda a: cmd_server(a.all))

    p = sub.add_parser("admin-test", help="Chromium smoke test of the wsd admin page, empty and busy, desktop and phone")
    p.add_argument("--out", type=Path, default=BUILD / "admin-test", help="where the screenshots go")
    p.set_defaults(run=lambda a: cmd_admin_test(a.out))

    p = sub.add_parser("load", help="load tests: bots against a local wsd, with limits (no name lists them)")
    p.add_argument("names", nargs="*", metavar="NAME")
    p.add_argument("--seconds", type=int, help="measure for this long instead of the scenario's time (a quick look)")
    p.set_defaults(run=lambda a: cmd_load(a.names, a.seconds))

    p = sub.add_parser("vulncheck", help="govulncheck over the wsd and loadbot binaries (known vulnerabilities)")
    p.set_defaults(run=lambda a: cmd_vulncheck())
