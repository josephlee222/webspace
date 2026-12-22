"""The last release against this one, both ways."""

from __future__ import annotations

import argparse
import io
import json
import os
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path

from .core import BUILD, COMPAT_DIR, EXE, ROOT, free_port, host_target, need, run
from .server import build_loadbot, start_wsd, wsd_bin
from .spaces import cmd_assets, cmd_pack
from .app import setup_gut
from .tests import test_gut

# The last release (protocol 4: NPCs, prop sets, saved data, pane
# steppers; no canvases, procs or pieces). Phones run it until they update,
# so the new wsd and spaces must keep working for it, and the new app must
# keep working on its wsd.
COMPAT_OLD = "0.3.1"
# New load bots in the plaza while the old app is there.
COMPAT_BOTS = 3


def cmd_compat(old: str, only: str | None) -> None:
    """docs/compatibility.md: serves the new samples (packed, as the hosted
    servers do) from two servers and runs one test against each.

    old-app: the new wsd, with new visitors in the plaza (load bots with
    shared avatars pressing the notice board), and the old app built from
    the tag running tools/compat/test_compat_old_app.gd.
    old-server: the old wsd built from the tag, and the new app running
    client/tests/test_compat_old_server.gd."""
    need("git")
    need("go")
    work = BUILD / "compat"
    work.mkdir(parents=True, exist_ok=True)
    tag = f"v{old}"
    old_root = _compat_tree(tag, work / tag)
    cmd_assets()
    spaces = work / "spaces"
    shutil.rmtree(spaces, ignore_errors=True)
    cmd_pack([], spaces)
    # A space made in the editor with pieces older apps know (0.4.0 M25.9).
    made = work / "made"
    shutil.rmtree(made, ignore_errors=True)
    run(sys.executable, COMPAT_DIR / "made_space.py", made)
    run(wsd_bin(), "build", made)
    cmd_pack([made], spaces)
    names = sorted(p.parent.name for p in spaces.glob("*/space.json"))
    if only in (None, "old-app"):
        _compat_old_app(old_root, work, spaces, names)
    if only in (None, "old-server"):
        old_wsd = work / f"wsd-{old}{EXE}"
        run("go", "build", "-trimpath", "-o", old_wsd, "./cmd/wsd", cwd=old_root / "server", env={"CGO_ENABLED": "0"})
        _compat_old_server(old_wsd, work, spaces, names)
    print(f"compatibility with {tag}: ok")


def _compat_tree(tag: str, dest: Path) -> Path:
    """The tagged sources in dest (kept between runs, with their build/)."""
    probe = ["git", "rev-parse", "--verify", "-q", f"{tag}^{{commit}}"]
    found = subprocess.run(probe, cwd=ROOT, capture_output=True, text=True)
    if found.returncode != 0:
        shallow = subprocess.run(["git", "rev-parse", "--is-shallow-repository"], cwd=ROOT,
                                 capture_output=True, text=True).stdout.strip() == "true"
        run("git", "fetch", "-q", "--no-tags", *(["--depth=1"] if shallow else []), "origin",
            f"refs/tags/{tag}:refs/tags/{tag}")
        found = subprocess.run(probe, cwd=ROOT, capture_output=True, text=True)
    commit = found.stdout.strip()
    if not commit:
        sys.exit(f"no tag {tag}")
    stamp = dest / ".compat-commit"
    if stamp.exists() and stamp.read_text().strip() == commit:
        return dest
    shutil.rmtree(dest, ignore_errors=True)
    dest.mkdir(parents=True)
    # LFS files stay pointers, as in a CI checkout (no LFS download).
    tar = subprocess.run(["git", "archive", "--format=tar", commit], cwd=ROOT, capture_output=True,
                         env={**os.environ, "GIT_LFS_SKIP_SMUDGE": "1"})
    if tar.returncode != 0:
        sys.exit(f"git archive {tag}: {tar.stderr.decode(errors='replace')}")
    with tarfile.open(fileobj=io.BytesIO(tar.stdout)) as t:
        t.extractall(dest, filter="data")
    stamp.write_text(commit + "\n")
    return dest


def _compat_old_app(old_root: Path, work: Path, spaces: Path, names: list[str]) -> None:
    new_wsd = wsd_bin()
    loadbot = build_loadbot()
    # The old app first: its build takes minutes, the bots should not wait.
    run(sys.executable, old_root / "tools" / "build.py", "native", "-t", host_target(), cwd=old_root)
    port = free_port()
    base = f"http://127.0.0.1:{port}"
    config = work / "wsd-new.toml"
    config.write_text(
        f'listen = "127.0.0.1:{port}"\ndata_dir = {json.dumps(str(spaces))}\n'
        "[realtime]\nmax_conns_per_ip = 64\n"
        f"[avatars]\nenabled = true\ndir = {json.dumps(str(work / 'avatars'))}\n")
    shutil.rmtree(work / "avatars", ignore_errors=True)
    report = work / "old-app.json"
    report.unlink(missing_ok=True)
    shutil.copy2(COMPAT_DIR / "test_compat_old_app.gd", old_root / "client" / "tests" / "test_compat_old_app.gd")
    # The old app pins the same GUT (v0.1.6 and later): it gets ours, so its
    # own build.py finds it in place and clones nothing.
    setup_gut(old_root / "client")
    with open(work / "wsd-new.log", "wb") as log, open(work / "loadbot.log", "wb") as bot_log:
        wsd = start_wsd([new_wsd, "serve", "--config", config], base, log)
        # New visitors: protocol 4, two shared avatars, logic presses.
        bots = subprocess.Popen([str(loadbot), "-url", f"{base}/plaza", "-n", str(COMPAT_BOTS), "-avatars", "2",
                                 "-press", "pane_button:board:switch", "-press-hz", "0.2", "-area", "6",
                                 "-ramp", "1s", "-d", "30m"], stdout=bot_log, stderr=subprocess.STDOUT)
        try:
            run(sys.executable, old_root / "tools" / "build.py", "test", "gut", "--", "-gselect=test_compat_old_app",
                cwd=old_root, env={"COMPAT_URL": base, "COMPAT_SPACES": ",".join(names),
                                   "COMPAT_SPACES_DIR": str(spaces.resolve()),
                                   "COMPAT_BOTS": str(COMPAT_BOTS), "COMPAT_REPORT": str(report)})
            if bots.poll() is not None:
                sys.exit(f"the load bots stopped early: see {bot_log.name}")
        finally:
            bots.kill()
            wsd.kill()
    _compat_report(report, "the old app's test")


def _compat_old_server(old_wsd: Path, work: Path, spaces: Path, names: list[str]) -> None:
    port = free_port()
    base = f"http://127.0.0.1:{port}"
    report = work / "old-server.json"
    report.unlink(missing_ok=True)
    with open(work / "wsd-old.log", "wb") as log:
        wsd = start_wsd([old_wsd, "serve", "-dir", spaces, "-listen", f"127.0.0.1:{port}"], base, log)
        try:
            os.environ.update({"COMPAT_OLD_URL": base, "COMPAT_SPACES": ",".join(names),
                               "COMPAT_REPORT": str(report)})
            test_gut(["-gselect=test_compat_old_server"])
        finally:
            wsd.kill()
    _compat_report(report, "the new app's test")


def _compat_report(report: Path, what: str) -> None:
    """GUT passes when -gselect finds nothing, so each test writes a report."""
    if not report.exists():
        sys.exit(f"{what} did not run to the end (no {report.name})")
    print(f"{what}: {report.read_text().strip()}")


def add_commands(sub: argparse._SubParsersAction) -> None:
    p = sub.add_parser("compat", help="the last v0.1 app vs the new wsd and spaces, the new app vs the old wsd")
    p.add_argument("--old", default=COMPAT_OLD, metavar="X.Y.Z", help=f"the old release (default {COMPAT_OLD})")
    p.add_argument("--only", choices=["old-app", "old-server"], help="run one direction")
    p.set_defaults(run=lambda a: cmd_compat(a.old, a.only))
