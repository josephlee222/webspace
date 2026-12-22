"""Release files, and what the release workflow asks before it runs."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tarfile
import time
import zipfile
from pathlib import Path

from .core import DIST, ROOT
from .server import WSD_TARGETS, build_wsd
from .version import app_version
from .web import EXPORT as WEB_EXPORT, PACKED, pack, packed_version
from .ci import gh_api


def zip_dir(src: Path, dest: Path, root_name: str) -> None:
    with zipfile.ZipFile(dest, "w", zipfile.ZIP_DEFLATED) as z:
        for f in sorted(src.rglob("*")):
            if f.is_file():
                z.write(f, Path(root_name) / f.relative_to(src))


def package_server(v: str) -> None:
    if packed_version() != v:  # every release's wsd carries the browser app of the same version
        sys.exit(f"wsd {v} needs the browser app {v} (found: {packed_version() or 'none'}): run "
                 "python tools/build.py web --release first")
    for goos, goarch in WSD_TARGETS:
        exe = build_wsd(goos, goarch)
        name = f"wsd-{v}-{goos}-{goarch}"
        docs = [ROOT / "LICENSE", ROOT / "docs" / "getting-started.md", ROOT / "docs" / "hosting.md",
                ROOT / "server" / "wsd.example.toml"]
        docs = [d for d in docs if d.exists()]
        if goos == "windows":
            with zipfile.ZipFile(DIST / f"{name}.zip", "w", zipfile.ZIP_DEFLATED) as z:
                z.write(exe, f"{name}/wsd.exe")
                for d in docs:
                    z.write(d, f"{name}/{d.name}")
        else:
            with tarfile.open(DIST / f"{name}.tar.gz", "w:gz") as t:
                info = t.gettarinfo(str(exe), f"{name}/wsd")
                info.mode = 0o755
                with open(exe, "rb") as f:
                    t.addfile(info, f)
                for d in docs:
                    t.add(d, f"{name}/{d.name}")


def cmd_package(what: list[str]) -> None:
    """Copies exported apps (run `export TARGET --release` first) and builds the
    wsd archives into dist/, named with the version, then writes SHA256SUMS."""
    v = app_version()
    DIST.mkdir(exist_ok=True)
    export = ROOT / "export"
    for w in what:
        match w:
            case "windows":
                zip_dir(export / "windows", DIST / f"Webspace-{v}-windows-x64.zip", f"Webspace-{v}")
            case "android":
                for ext in ("apk", "aab"):
                    f = export / "android" / f"Webspace.{ext}"
                    if f.exists():
                        shutil.copy2(f, DIST / f"Webspace-{v}-android.{ext}")
            case "ios":
                zip_dir(export / "ios", DIST / f"Webspace-{v}-ios-xcode.zip", f"Webspace-{v}-ios")
            case "web":  # not a release file: the wsd builds after it carry it
                pack(WEB_EXPORT, PACKED, v)
            case "server":
                package_server(v)
    cmd_checksums(DIST)


def cmd_checksums(folder: Path) -> None:
    lines = []
    for f in sorted(folder.iterdir()):
        if f.is_file() and f.name != "SHA256SUMS":
            lines.append(f"{hashlib.sha256(f.read_bytes()).hexdigest()}  {f.name}\n")
    (folder / "SHA256SUMS").write_text("".join(lines))
    print("".join(lines), end="")


# Used by .github/workflows/release.yml through the GitHub API (`gh api`, with
# GH_TOKEN and GITHUB_REPOSITORY set as in Actions).

# Workflows whose latest result on main must be green before a release. The
# client workflow is judged by its summary job, which leaves out the macOS and
# iOS builds (hosted Mac runners are often unavailable).
RELEASE_CHECKS = {"ci.yml": "", "client.yml": "Client checks passed", "server.yml": "Server checks passed",
                  "samples.yml": "Sample checks passed"}
# Everything a GDExtension library is built from: a release reuses a library
# that main's checks built from the same files instead of building it again.
# VERSION: CMake reads it into core::version() (the app version apps send).
NATIVE_INPUTS = ("VERSION", "client/native", "proto/cpp", "proto/webspace.fbs", "tools/build.py",
                 "tools/buildkit/core.py", "tools/buildkit/native.py", "tools/buildkit/emscripten.py",
                 ".github/actions/build-gdextension", ".github/actions/setup-sccache")
RELEASE_LIBS = ("windows-x64", "android-arm64", "ios-arm64", "web")


def cmd_release_gate(wait_minutes: int) -> None:
    """Refuse a release while main's latest checks are red. Waits for checks
    still running (a release started right after a merge), up to wait_minutes."""
    repo = os.environ["GITHUB_REPOSITORY"]
    deadline = time.monotonic() + wait_minutes * 60
    failed = []
    for workflow, job in RELEASE_CHECKS.items():
        while True:
            runs = gh_api(f"repos/{repo}/actions/workflows/{workflow}/runs?branch=main&event=push&per_page=1")
            run_ = (runs.get("workflow_runs") or [None])[0]
            if run_ is None:
                break
            status, result = run_["status"], run_["conclusion"]
            if job:  # judge by that one job; the run may wait hours for a Mac
                jobs = gh_api(f"repos/{repo}/actions/runs/{run_['id']}/jobs?per_page=100")["jobs"]
                j = next((j for j in jobs if j["name"] == job), None)
                status, result = (j["status"], j["conclusion"]) if j else (status, "missing")
            if status == "completed":
                break
            if time.monotonic() > deadline:
                sys.exit(f"{workflow} on main is still running after {wait_minutes} min: {run_['html_url']}")
            print(f"waiting for {workflow} on main to finish: {run_['html_url']}", flush=True)
            time.sleep(30)
        if run_ is None:
            print(f"{workflow}: no runs on main yet")
            continue
        print(f"{workflow} ({run_['head_sha'][:7]}): {result}")
        if result != "success":
            failed.append(f"{workflow}: {result} {run_['html_url']}")
    if failed:
        sys.exit("main's latest checks did not pass, so nothing was released. Fix or re-run them, then "
                 "start the release again.\n" + "\n".join(failed))


def reusable_lib_run(repo: str, target: str) -> str:
    """Id of the newest run on main that uploaded a release library for
    `target` built from the same NATIVE_INPUTS as HEAD, or ""."""
    found = gh_api(f"repos/{repo}/actions/artifacts?name=gdextension-{target}-release&per_page=50")
    for art in sorted(found.get("artifacts", []), key=lambda a: a["created_at"], reverse=True):
        wr = art.get("workflow_run") or {}
        sha = wr.get("head_sha", "")
        if art.get("expired") or wr.get("head_branch") != "main" or not sha:
            continue
        if subprocess.run(["git", "cat-file", "-e", f"{sha}^{{commit}}"], cwd=ROOT,
                          capture_output=True).returncode != 0:
            continue
        if subprocess.run(["git", "diff", "--quiet", sha, "HEAD", "--", *NATIVE_INPUTS], cwd=ROOT).returncode == 0:
            print(f"{target}: reusing the library from run {wr['id']} ({sha[:7]})")
            return str(wr["id"])
    print(f"{target}: no library from the same sources, building it")
    return ""


def cmd_release_libs() -> None:
    """Writes `libs` (target -> run id to download from, "" = build here) and
    `build` (targets to build, without iOS) to GITHUB_OUTPUT."""
    repo = os.environ["GITHUB_REPOSITORY"]
    libs = {t: reusable_lib_run(repo, t) for t in RELEASE_LIBS}
    build = [t for t in RELEASE_LIBS if not libs[t] and t != "ios-arm64"]
    out = f"libs={json.dumps(libs)}\nbuild={json.dumps(build)}\n"
    print(out, end="")
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a") as f:
            f.write(out)


def add_commands(sub: argparse._SubParsersAction) -> None:
    p = sub.add_parser("package", help="release files into dist/ (export TARGET --release first)")
    p.add_argument("what", nargs="+", choices=["windows", "android", "ios", "web", "server"])
    p.set_defaults(run=lambda a: cmd_package(a.what))

    p = sub.add_parser("release-gate", help="CI: fail when main's latest checks are not green")
    p.add_argument("--wait", type=int, default=60, metavar="MIN", help="wait this long for running checks")
    p.set_defaults(run=lambda a: cmd_release_gate(a.wait))

    p = sub.add_parser("release-libs", help="CI: find release libraries main already built from the same sources")
    p.set_defaults(run=lambda a: cmd_release_libs())

    p = sub.add_parser("checksums", help="write SHA256SUMS for a folder of release files")
    p.add_argument("folder", type=Path, nargs="?", default=DIST)
    p.set_defaults(run=lambda a: cmd_checksums(a.folder))
