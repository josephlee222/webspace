"""Paths and small helpers every step uses."""

from __future__ import annotations

import os
import platform
import shutil
import socket
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CLIENT = ROOT / "client"
NATIVE = CLIENT / "native"
BUILD = ROOT / "build"
TARGETS = ["linux-x64", "windows-x64", "macos", "android-arm64", "android-x86_64", "ios-arm64", "web"]
DIST = ROOT / "dist"
SERVER = ROOT / "server"  # the Go module
EXE = ".exe" if os.name == "nt" else ""


def run(*cmd: str | Path, cwd: Path = ROOT, env: dict | None = None) -> None:
    args = [str(c) for c in cmd]
    print("+", " ".join(args), flush=True)
    full_env = {**os.environ, **env} if env else None
    if subprocess.run(args, cwd=cwd, env=full_env).returncode != 0:
        sys.exit(f"failed: {' '.join(args)}")


def need(tool: str) -> str:
    found = shutil.which(tool)
    if not found:
        sys.exit(f"{tool} is not on PATH")
    return found


def godot() -> str:
    return os.environ.get("GODOT") or need("godot")


def host_target() -> str:
    return {"Linux": "linux-x64", "Windows": "windows-x64", "Darwin": "macos"}.get(platform.system(), "linux-x64")


def build_dir(target: str, release: bool) -> Path:
    return BUILD / (f"{target}-release" if release else target)


# Space builds at once by default: each holds a few hundred MB of voxels.
ASSET_JOBS_MAX = 4


def run_parallel(commands: list[list], jobs: int, env: dict | None = None) -> None:
    """Runs commands `jobs` at a time (with `env` added), printing each one's output in one
    piece when it ends (in the order given), and stops at the first
    failure, like run()."""
    from concurrent.futures import ThreadPoolExecutor

    def one(cmd: list) -> tuple[list[str], subprocess.CompletedProcess]:
        args = [str(c) for c in cmd]
        return args, subprocess.run(args, cwd=ROOT, env={**os.environ, **(env or {})}, capture_output=True,
                                    text=True)

    with ThreadPoolExecutor(max_workers=max(1, jobs)) as pool:
        for args, res in pool.map(one, commands):
            print("+", " ".join(args), flush=True)
            sys.stdout.write(res.stdout)
            sys.stderr.write(res.stderr)
            sys.stdout.flush()
            if res.returncode != 0:
                pool.shutdown(cancel_futures=True)
                sys.exit(f"failed: {' '.join(args)}")

COMPAT_DIR = ROOT / "tools" / "compat"


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def git_out(*args: str) -> str:
    """git's output in the repository, "" when git or the repository is missing."""
    try:
        p = subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True)
    except OSError:
        return ""
    return p.stdout.strip() if p.returncode == 0 else ""


def make_executable(path: Path) -> None:
    """CI artifacts come back without the executable bit, and go build -o
    writes over an existing file keeping its mode, so a wsd restored from
    an artifact stays unrunnable after a fresh build too."""
    if os.name != "nt" and path.is_file() and not os.access(path, os.X_OK):
        path.chmod(path.stat().st_mode | 0o111)


def link_tree(src: Path, dst: Path) -> None:
    """Copies a folder that will only be read: hard links where the disk
    allows, so a city of hundreds of MB takes no time or space."""
    def link(a: str, b: str) -> None:
        try:
            os.link(a, b)
        except OSError:
            shutil.copy2(a, b)

    shutil.copytree(src, dst, copy_function=link)


def fetch(url: str, tries: int = 4) -> bytes:
    """Downloads a pinned tool, trying again after a dropped connection
    (CI runners see GitHub refuse a release download now and then)."""
    for attempt in range(1, tries + 1):
        print(f"downloading {url}" + (f" (try {attempt} of {tries})" if attempt > 1 else ""))
        try:
            with urllib.request.urlopen(url, timeout=120) as r:
                return r.read()
        except OSError as e:  # urllib.error.URLError and timeouts are OSErrors
            if attempt == tries:
                sys.exit(f"could not download {url}: {e}")
            time.sleep(2 ** attempt)
    raise AssertionError("unreachable")


def tool_cache(name: str) -> Path:
    return Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "webspace" / name


def xvfb(cmd: list[str], what: str) -> list[str]:
    """Wraps a Godot command that needs a display in xvfb-run on Linux CI."""
    if platform.system() == "Linux" and not os.environ.get("DISPLAY"):
        if not shutil.which("xvfb-run"):
            sys.exit(f"{what}: needs a display; install xvfb (xvfb-run)")
        return ["xvfb-run", "-a", "-s", "-screen 0 1920x1080x24", *cmd]
    return cmd
