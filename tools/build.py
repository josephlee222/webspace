#!/usr/bin/env python3
"""One entry point for building and testing 3D Webspace.

Plain Python 3.10+ (standard library only), so it runs the same on Windows,
macOS and Linux without bash or make.

    python tools/build.py assets [--check] [--city]
                                                  generate sample spaces + avatars
    python tools/build.py native [-t TARGET] [--release]
                                                  build the GDExtension into client/bin
    python tools/build.py test [core|gut|go|all] [--race] [--shards N]
                                                  run tests (default: all); --shards N
                                                  runs GUT in N parallel processes
    python tools/build.py fuzz [--seconds 60]     libFuzzer run of the parsers (clang)
    python tools/build.py export TARGET [--release] [--skip-native]
                                                  export the app to export/TARGET/
    python tools/build.py server [--all]          build wsd into build/wsd/
    python tools/build.py proto [--check]         regenerate protocol code
    python tools/build.py pack [SPACE...] [-o OUT]
                                                  pack spaces (meshopt + KTX2) into build/packed/
    python tools/build.py smoke [--apk APK]       run an Android APK on a connected emulator
                                                  (export android-emulator first)
    python tools/build.py theme                   regenerate client/ui/theme.tres from the
                                                  design tokens (UiTokens, ThemeBuilder)
    python tools/build.py package WHAT...         release files into dist/ (windows, android,
                                                  ios, server) plus dist/SHA256SUMS
    python tools/build.py crash-test              force a crash and check the next start
                                                  writes a crash report (plan M6.9)
    python tools/build.py admin-test [--out DIR]  Chromium smoke test of the wsd admin page,
                                                  empty and busy, desktop and phone widths
    python tools/build.py compat [--old X.Y.Z] [--only old-app|old-server]
                                                  the last v0.1 app against the new wsd and
                                                  spaces, and the new app against the old wsd
    python tools/build.py docs                    check the docs (links, index, page template,
                                                  commands named, VERSIONS.md)
    python tools/build.py load [NAME...] [--seconds N]
                                                  load tests: bots against a local wsd, with
                                                  limits; no name lists them
    python tools/build.py vulncheck               known vulnerabilities in the wsd and loadbot builds
    python tools/build.py ci-times [--runs N]     median wall time of each CI workflow's recent runs
    python tools/build.py version [--check]       print the app version (VERSION or the tag)

Targets: linux-x64, windows-x64, macos, android-arm64, android-x86_64
(emulator debug builds), ios-arm64 (the CMake
configure presets in client/native/CMakePresets.json). The default is this
machine. Debug builds go to build/<target>, release builds to
build/<target>-release.

Tools it expects on PATH: cmake (3.28+), ninja, go, and godot (or set GODOT
to the editor binary). Windows native builds need an MSVC developer prompt;
Android needs ANDROID_NDK_HOME.
"""

from __future__ import annotations

import argparse
import hashlib
import importlib.util
import io
import json
import os
import platform
import re
import shutil
import socket
import stat
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.request
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CLIENT = ROOT / "client"
NATIVE = CLIENT / "native"
BUILD = ROOT / "build"

PEBBLE_VERSION = "v2.8.0"  # ACME test CA for server/internal/certs; keep in sync with VERSIONS.md
GOVULNCHECK_VERSION = "v1.11.0"  # keep in sync with VERSIONS.md
GUT_VERSION = "v9.7.1"  # keep in sync with VERSIONS.md
FLATC_VERSION = "26.12.11"  # keep in sync with VERSIONS.md
GLTFPACK_VERSION = "1.3"  # keep in sync with VERSIONS.md
# Release zip and its sha256 per host OS (github.com/zeux/meshoptimizer releases).
GLTFPACK_ZIPS = {
    "Linux": ("gltfpack-ubuntu.zip", "0666d9dc40d60fe5b9a45f3fc24f8e6ca87112974bd5de9ca57152aa13d06017"),
    "Darwin": ("gltfpack-macos.zip", "1002fe6a437aa005eca541502c27b8d2b184f91f4ad0c6d282e3614a1e35e75a"),
    "Windows": ("gltfpack-windows.zip", "f6e9c09d66af23da3da71b86f0652d2413e81c734e0aecd1cd3d0e6e6e8645c0"),
}
# Hosts with no release binary (Linux arm64) build gltfpack from these
# sources, as upstream builds its releases: meshoptimizer v1.3 with BasisU
# from zeux/basis_universal's gltfpack branch. Same commits as
# deploy/Dockerfile; keep in sync with VERSIONS.md.
GLTFPACK_MESHOPT_COMMIT = "9e1f07b159d3cb777f1c67ed31fc11fd117986f4"
GLTFPACK_BASISU_COMMIT = "88e813c46b3ff42e56ef947b3fa11eeee7a504b0"

TARGETS = ["linux-x64", "windows-x64", "macos", "android-arm64", "android-x86_64", "ios-arm64"]
# Godot export preset and output file per export target.
EXPORTS = {
    "windows": ("Windows Desktop", "windows-x64", "windows/Webspace.exe"),
    "android": ("Android", "android-arm64", "android/Webspace.apk"),
    # Google Play upload: the same preset as an Android App Bundle.
    "android-aab": ("Android", "android-arm64", "android/Webspace.aab"),
    # x86_64 debug build for the emulator smoke test (and Chromebooks).
    "android-emulator": ("Android Emulator", "android-x86_64", "android-emulator/Webspace.apk"),
    "ios": ("iOS", "ios-arm64", "ios/Webspace.ipa"),
}
# Shader baker (plan M5.7): the editor must run the target's renderer on a
# RenderingDevice while exporting. Linux hosts bake Vulkan only (Windows and
# Android); iOS needs Metal, which only a macOS host bakes, so its preset has
# the baker off.
BAKE_RENDERER = {"windows": "forward_plus", "android": "mobile", "android-aab": "mobile"}
# Preset options changed for one export only (export_presets.cfg is put back
# afterwards). The version comes from VERSION or WEBSPACE_VERSION (a tag).
EXPORT_OVERRIDES = {"android-aab": {"gradle_build/export_format": "1"}}
# Godot reads the release keystore from these (Android release exports).
ANDROID_KEYSTORE_ENV = ("GODOT_ANDROID_KEYSTORE_RELEASE_PATH", "GODOT_ANDROID_KEYSTORE_RELEASE_USER",
                        "GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD")
DIST = ROOT / "dist"
# Samples too heavy for every run (hundreds of MB): built only when asked.
HEAVY_SAMPLES = {"city"}
SERVER = ROOT / "server"  # the Go module
WSD_TARGETS = [(o, a) for o in ("linux", "windows", "darwin") for a in ("amd64", "arm64")]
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


# --- assets -----------------------------------------------------------------


GLTFGEN_REQUIREMENTS = ROOT / "tools" / "gltfgen" / "requirements.txt"


def ensure_gltfgen_deps() -> None:
    """numpy for the voxel kit (tools/gltfgen/requirements.txt). Installed
    with pip when missing; on CI runners whose system Python refuses pip
    (PEP 668), into the user site instead."""
    pinned = next((ln.split("==")[1].strip() for ln in GLTFGEN_REQUIREMENTS.read_text().splitlines()
                   if ln.startswith("numpy==")), "")
    try:
        import numpy  # noqa: F401  (only to see whether it is there)
        if numpy.__version__ != pinned:
            print(f"note: numpy {numpy.__version__} is installed; the samples are made with {pinned} "
                  f"(pip install -r {GLTFGEN_REQUIREMENTS.relative_to(ROOT)})")
        return
    except ImportError:
        pass
    cmd = [sys.executable, "-m", "pip", "install", "--disable-pip-version-check", "-q", "-r", str(GLTFGEN_REQUIREMENTS)]
    print("+", " ".join(cmd), flush=True)
    if subprocess.run(cmd).returncode == 0:
        return
    if os.environ.get("CI"):
        run(*cmd, "--user", "--break-system-packages")
        return
    sys.exit(f"the sample generators need numpy: {sys.executable} -m pip install -r "
             f"{GLTFGEN_REQUIREMENTS.relative_to(ROOT)} (in a virtual environment if your Python refuses)")


def cmd_assets(check: bool = False, city: bool = False, jobs: int = 0) -> None:
    """Sample spaces (samples/*/generate.py), the built-in avatars, the
    test avatars for avatar import and the neon test corner.
    Heavy samples (Neon City) only with city=True. Each space builds in
    its own process, `jobs` at a time (0: one per two cores, at most
    ASSET_JOBS_MAX); every build writes only its own folder and the kit is
    deterministic, so the bytes are the same however many run at once."""
    ensure_gltfgen_deps()
    py = sys.executable
    flag = ["--check"] if check else []
    wsd = wsd_bin()  # once: every generator hands its source to it
    builds = [[py, gen, *flag] for gen in sorted((ROOT / "samples").glob("*/generate.py"))
              if gen.parent.name not in HEAVY_SAMPLES or city]
    sources = sorted((ROOT / "samples").glob("*/voxspace.json"))
    builds += [[wsd, "build", *flag, source.parent] for source in sources]
    builds += [[py, CLIENT / "avatar" / "models" / "generate.py"],
               [py, ROOT / "tools" / "gltfgen" / "avatar_fixtures.py"],  # test avatars (v0.2 M9.7)
               [py, ROOT / "tools" / "gltfgen" / "neon_fixtures.py"],  # neon test corner (0.4.0 M20-A)
               [py, ROOT / "tools" / "gltfgen" / "canvas_fixtures.py", "--space"],  # 30 build canvases (M20-C)
               [py, ROOT / "tools" / "gltfgen" / "district_fixtures.py"],  # 3 x 3 streamed test city (M24-A)
               [py, ROOT / "tools" / "gltfgen" / "traffic_fixtures.py"]]  # 400 cars on 12 lanes (M24-B)
    run_parallel(builds, jobs or min(ASSET_JOBS_MAX, max(1, (os.cpu_count() or 2) // 2)), env={"WSD_BIN": str(wsd)})
    bundle_sample(packed=False)
    copy_piece_library()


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


VOXSPACE = ROOT / "tools" / "gltfgen" / "voxspace.py"


def cmd_space(folders: list[Path], check: bool) -> None:
    """Builds voxel space sources (voxspace.json + voxels/*.vox) into
    scene.glb + space.json and logic files with `wsd build`;
    docs/voxel-spaces.md."""
    run(wsd_bin(), "build", *(["--check"] if check else []), *folders)


# Packages whose floating point must come out the same on every CPU: the
# voxel space builder and the number formatting it writes with.
SAME_BYTES_PACKAGES = ["./internal/voxbuild", "./internal/pyjson"]
# Fused multiply-add instructions (arm64, ppc64, s390x, riscv64): one rounds
# once where x64 rounds twice, so the last bit differs.
FUSED_OPS = re.compile(r"\b(FMADD[DS]|FMSUB[DS]|FNMADD[DS]|FNMSUB[DS]|FMADD|FMSUB|FNMADD|FNMSUB)\b")


def cmd_rounding() -> None:
    """Refuses fused multiply-adds in wsd's voxel builder, compiled for the
    chips that have them: a space must be the same bytes whichever machine
    builds it (its hash is in space.json and in apps' caches). The builder's
    own tests compare bytes on the machine they run on; this looks at the
    others."""
    need("go")
    for arch in ("arm64", "ppc64le", "s390x", "riscv64"):
        asm = subprocess.run(["go", "build", "-gcflags=-S", *SAME_BYTES_PACKAGES], cwd=ROOT / "server",
                             env={**os.environ, "GOARCH": arch, "GOOS": "linux"}, capture_output=True, text=True)
        if asm.returncode != 0:
            sys.exit(f"rounding: go build for {arch} failed:\n{asm.stderr[-2000:]}")
        fused = [line.strip() for line in asm.stderr.splitlines() if FUSED_OPS.search(line)]
        if fused:
            sys.exit(f"rounding: fused multiply-adds in the builder on {arch} (round each product first: "
                     f"float64(a*b) + c):\n" + "\n".join(fused[:20]))
    print("rounding: no fused multiply-adds in the voxel builder")


# The piece library (docs/pieces.md) and the app's copy of its JSON files,
# made on every import of the client and not committed.
PIECE_LIBRARY = ROOT / "server" / "internal" / "pieces" / "library"
APP_PIECES = CLIENT / "creator" / "pieces"


def copy_piece_library() -> None:
    """The templates, When/Then steps and block font the editor reads
    (res://creator/pieces). Only changed files are written, so Godot does
    not import the rest again."""
    APP_PIECES.mkdir(parents=True, exist_ok=True)
    want = {p.name: p.read_bytes() for p in PIECE_LIBRARY.glob("*.json")}
    for old in APP_PIECES.glob("*.json"):
        if old.name not in want:
            old.unlink()
    for name, data in want.items():
        path = APP_PIECES / name
        if not path.exists() or path.read_bytes() != data:
            path.write_bytes(data)


def import_client() -> str:
    """Imports the client project, with the files it gets from elsewhere in
    the repository, and returns the Godot to run it with."""
    copy_piece_library()
    g = godot()
    subprocess.run([g, "--headless", "--path", CLIENT, "--import"], capture_output=True)
    return g


def cmd_new_space(folder: Path, title: str, size: float, voxel: float, force: bool) -> None:
    """Writes the starter voxel space into FOLDER and builds it."""
    ensure_gltfgen_deps()
    run(sys.executable, VOXSPACE, folder, "--title", title, "--size", str(size), "--voxel", str(voxel),
        *(["--force"] if force else []))
    cmd_space([folder], check=False)
    print(f"next: edit {folder / 'voxels'}/*.vox in Goxel or MagicaVoxel (or {folder / 'voxspace.json'}), then\n"
          f"  python tools/build.py space {folder}\n  python tools/build.py shots {folder}")


def _space_folder(name: str) -> Path:
    """A sample name (samples/NAME) or a path to a space folder."""
    folder = ROOT / "samples" / name
    return folder if folder.is_dir() and "/" not in name and "\\" not in name else Path(name).resolve()


# Where the bundled sample goes in the app (BundledSample.DIR), whichever
# sample it is.
BUNDLED_SAMPLE_DIR = CLIENT / "spaces" / "sample"


def bundled_sample() -> str:
    """The sample built into the app: webspace/bundled_sample in
    client/project.godot (BundledSample.SETTING), "plaza" when unset."""
    section = ""
    for line in (CLIENT / "project.godot").read_text().splitlines():
        line = line.strip()
        if line.startswith("["):
            section = line
        elif section == "[webspace]" and line.startswith("bundled_sample="):
            name = line.split("=", 1)[1].strip().strip('"')
            if not re.fullmatch(r"[A-Za-z0-9_-]+", name) or not (ROOT / "samples" / name).is_dir():
                sys.exit(f"webspace/bundled_sample: no sample named {name!r} under samples/")
            return name
    return "plaza"


def bundle_sample(packed: bool) -> None:
    """Copies the bundled sample into the app (res://spaces/sample) so it
    opens offline. Exports bundle the packed copy (meshopt + KTX2, about a
    sixth of the size, the same file wsd serves); the editor and tests use the
    plain one, which needs no gltfpack. Other folders under client/spaces/
    (an earlier bundle, such as 0.3's spaces/plaza) are generated copies and
    are removed, so an export never carries two samples."""
    name = bundled_sample()
    src = ROOT / "samples" / name
    if packed:
        cmd_pack([src], BUILD / "bundle")
        src = BUILD / "bundle" / name
    for old in (CLIENT / "spaces").iterdir():
        if old.is_dir() and old != BUNDLED_SAMPLE_DIR:
            shutil.rmtree(old)
    BUNDLED_SAMPLE_DIR.mkdir(parents=True, exist_ok=True)
    for f in ("scene.glb", "space.json"):
        shutil.copy2(src / f, BUNDLED_SAMPLE_DIR / f)


# --- native -----------------------------------------------------------------


def compiler_cache(target: str) -> list[str]:
    """CMake flags that put sccache (or ccache) in front of the compiler, so
    unchanged godot-cpp and core files are not compiled again; CI keeps the
    cache between runs (.github/actions/setup-sccache). WEBSPACE_CCACHE picks
    the tool (sccache, ccache, or none to turn it off); by default the first
    one on PATH is used, and none is fine."""
    choice = os.environ.get("WEBSPACE_CCACHE", "").strip().lower()
    if choice == "none":
        return []
    tool = shutil.which(choice) if choice else (shutil.which("sccache") or shutil.which("ccache"))
    if not tool:
        if choice:
            sys.exit(f"WEBSPACE_CCACHE={choice} but it is not on PATH")
        return []
    flags = [f"-DCMAKE_C_COMPILER_LAUNCHER={tool}", f"-DCMAKE_CXX_COMPILER_LAUNCHER={tool}"]
    if target.startswith("windows"):
        # MSVC's /Zi writes one shared .pdb that no compiler cache can store;
        # /Z7 keeps debug info in each object instead (CMake policy CMP0141).
        flags.append("-DCMAKE_MSVC_DEBUG_INFORMATION_FORMAT=Embedded")
    return flags


def cmd_native(target: str, release: bool) -> Path:
    need("cmake")
    out = build_dir(target, release)
    configure = ["cmake", "--preset", target, "-B", out, *compiler_cache(target)]
    if release:
        configure += ["-DCMAKE_BUILD_TYPE=Release", "-DWEBSPACE_GODOT_TARGET=template_release"]
    run(*configure, cwd=NATIVE)
    run("cmake", "--build", out, "--parallel", cwd=NATIVE)
    if target.startswith("android"):
        check_page_alignment(target, release)
    return out


# Google Play: apps targeting Android 15+ must run on 16 KB page devices, so
# every LOAD segment of a native library must be aligned to at least 16 KB.
PAGE_ALIGN = 0x4000


def check_page_alignment(target: str, release: bool) -> None:
    abi = {"android-arm64": "arm64", "android-x86_64": "x86_64"}[target]
    lib = CLIENT / "bin" / f"libwebspace.android.template_{'release' if release else 'debug'}.{abi}.so"
    ndk = os.environ.get("ANDROID_NDK_HOME", "")
    readelf = next(iter(Path(ndk).glob("toolchains/llvm/prebuilt/*/bin/llvm-readelf*")), None) if ndk else None
    readelf = str(readelf) if readelf else shutil.which("llvm-readelf") or shutil.which("llvm-readelf-18")
    if not readelf:
        sys.exit("llvm-readelf not found (set ANDROID_NDK_HOME): cannot check 16 KB page alignment")
    out = subprocess.run([readelf, "-lW", str(lib)], capture_output=True, text=True, check=True).stdout
    aligns = [int(line.split()[-1], 16) for line in out.splitlines() if line.strip().startswith("LOAD")]
    if not aligns or min(aligns) < PAGE_ALIGN:
        sys.exit(f"{lib.name}: LOAD segments aligned to {[hex(a) for a in aligns]}, need at least {hex(PAGE_ALIGN)}")
    print(f"{lib.name}: LOAD segments aligned to {hex(min(aligns))} (16 KB pages OK)")


# --- tests ------------------------------------------------------------------


def test_core(target: str) -> None:
    """Catch2: client/native/core and the protocol round-trips."""
    out = cmd_native(target, release=False)
    run("ctest", "--test-dir", out, "--output-on-failure")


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


def test_go(race: bool) -> None:
    need("go")
    unformatted = subprocess.run(["gofmt", "-l", "."], cwd=SERVER, capture_output=True, text=True).stdout
    # Generated FlatBuffers code is gofmt'ed by `proto`, so nothing is exempt.
    if unformatted.strip():
        sys.exit("gofmt needed:\n" + unformatted)
    run("go", "vet", "./...", cwd=SERVER)
    peb = pebble()
    run("go", "test", *(["-race"] if race else []), "./...", cwd=SERVER, env={"PEBBLE": peb} if peb else None)


def setup_gut(client: Path = CLIENT) -> None:
    """The pinned GUT in client/addons/gut (another checkout's client, the
    compat run's old app, gets a copy of ours rather than a second clone)."""
    dest = client / "addons" / "gut"
    marker = dest / ".version"
    if marker.exists() and marker.read_text().strip() == GUT_VERSION:
        return
    if client != CLIENT:
        setup_gut()
        shutil.rmtree(dest, ignore_errors=True)
        shutil.copytree(CLIENT / "addons" / "gut", dest)
        return
    need("git")
    with tempfile.TemporaryDirectory() as tmp:
        for attempt in range(1, 5):
            shutil.rmtree(f"{tmp}/gut", ignore_errors=True)
            r = subprocess.run(["git", "clone", "-q", "--depth", "1", "--branch", GUT_VERSION,
                                "https://github.com/bitwes/Gut.git", f"{tmp}/gut"])
            if r.returncode == 0:
                break
            if attempt == 4:
                sys.exit(f"could not clone GUT {GUT_VERSION}")
            time.sleep(2 ** attempt)  # CI runners see GitHub drop a connection now and then
        shutil.rmtree(dest, ignore_errors=True)
        shutil.copytree(Path(tmp) / "gut" / "addons" / "gut", dest)
    marker.write_text(GUT_VERSION + "\n")


GUT_OUT = BUILD / "gut"
# Seconds per test script from the last full run (build.py test gut
# --record-durations), used to split scripts evenly over parallel shards.
GUT_DURATIONS = CLIENT / "tests" / "durations.json"
GUT_PORT_STRIDE = 1000  # each shard's port range (tests/helpers/free_ports.gd)


def gut_scripts() -> list[str]:
    """Every GUT test script, as GUT finds them (-gdir=res://tests with
    subfolders, prefix test_, suffix .gd)."""
    tests = CLIENT / "tests"
    return sorted("res://" + p.relative_to(CLIENT).as_posix() for p in tests.rglob("test_*.gd"))


def split_shards(scripts: list[str], count: int, durations: dict[str, float]) -> list[list[str]]:
    """Longest first onto the least loaded shard, so shards finish together.
    A script with no recorded time counts as the median of the known ones."""
    known = sorted(durations.values())
    guess = known[len(known) // 2] if known else 1.0
    cost = {s: float(durations.get(s.removeprefix("res://tests/"), guess)) for s in scripts}
    shards: list[list[str]] = [[] for _ in range(count)]
    load = [0.0] * count
    for s in sorted(scripts, key=lambda x: (-cost[x], x)):
        i = load.index(min(load))
        shards[i].append(s)
        load[i] += cost[s]
    return [sorted(sh) for sh in shards]


def parse_shard(value: str | None) -> tuple[int, int] | None:
    if not value:
        return None
    m = re.fullmatch(r"(\d+)/(\d+)", value)
    if not m or not 1 <= int(m.group(1)) <= int(m.group(2)):
        sys.exit(f"test: --shard takes K/N with 1 <= K <= N, not {value!r}")
    return int(m.group(1)), int(m.group(2))


def test_gut(extra: list[str], shards: int = 1, shard: tuple[int, int] | None = None,
             record: bool = False) -> None:
    """GUT over client/tests. --shards N runs N Godot processes at once, each
    on its share of the scripts, with its own user:// folder and port range;
    --shard K/N runs one of them. The merged JUnit report goes to
    build/gut/junit.xml; --record-durations also rewrites
    client/tests/durations.json from it."""
    setup_gut()
    cmd_assets()
    cmd_pack([], BUILD / "packed")  # test_packed_space.gd loads build/packed/plaza
    # The room tests (test_presence.gd) run against a real wsd.
    wsd = str(wsd_bin())
    g = import_client()
    if GUT_OUT.exists():
        shutil.rmtree(GUT_OUT)
    GUT_OUT.mkdir(parents=True)
    # The pre-run hook keeps every test off real servers (tests/helpers/gut_pre_run.gd).
    base = [g, "--headless", "--path", str(CLIENT), "-s", "res://addons/gut/gut_cmdln.gd", "-gexit",
            "-gpre_run_script=res://tests/helpers/gut_pre_run.gd"]
    picked = any(a.startswith(("-gselect", "-gtest", "-gdir")) for a in extra)
    count = shard[1] if shard else shards
    if count <= 1 or picked:
        if shard or shards > 1:
            print("test: -gselect/-gtest/-gdir given, so one process runs them")
        report = GUT_OUT / "shard-1.xml"
        own_list = any(a.startswith(("-gtest", "-gdir")) for a in extra)  # -gselect filters -gdir
        run(*base, *([] if own_list else ["-gdir=res://tests", "-ginclude_subdirs"]),
            f"-gjunit_xml_file={report}", *extra, env={"WSD_BIN": wsd})
        _gut_report([report], record, [] if picked else gut_scripts())
        return
    durations = json.loads(GUT_DURATIONS.read_text()) if GUT_DURATIONS.exists() else {}
    plan = split_shards(gut_scripts(), count, durations)
    which = [shard[0]] if shard else list(range(1, count + 1))
    procs = []
    for k in which:
        scripts = plan[k - 1]
        home = GUT_OUT / f"shard-{k}"
        env = {**os.environ, "WSD_BIN": wsd, "WEBSPACE_TEST_PORT_OFFSET": str((k - 1) * GUT_PORT_STRIDE),
               # A user:// and cache folder per shard (Linux, Windows, macOS).
               "XDG_DATA_HOME": str(home / "data"), "XDG_CACHE_HOME": str(home / "cache"),
               "APPDATA": str(home / "data"), "LOCALAPPDATA": str(home / "cache")}
        if platform.system() == "Darwin":
            env["HOME"] = str(home)
        for d in ("data", "cache"):
            (home / d).mkdir(parents=True, exist_ok=True)
        log = open(GUT_OUT / f"shard-{k}.log", "w", encoding="utf-8")
        cmd = [*base, "-gtest=" + ",".join(scripts), f"-gjunit_xml_file={GUT_OUT / f'shard-{k}.xml'}", *extra]
        print(f"+ shard {k}/{count}: {len(scripts)} scripts", flush=True)
        procs.append((k, subprocess.Popen(cmd, cwd=ROOT, env=env, stdout=log, stderr=subprocess.STDOUT), log))
    failed = []
    for k, proc, log in procs:
        code = proc.wait()
        log.close()
        print(f"\n===== GUT shard {k}/{count} (exit {code}) =====", flush=True)
        sys.stdout.write((GUT_OUT / f"shard-{k}.log").read_text(encoding="utf-8", errors="replace"))
        if code != 0:
            failed.append(k)
    _gut_report([GUT_OUT / f"shard-{k}.xml" for k in which], record,
                [s for k in which for s in plan[k - 1]])
    if failed:
        sys.exit(f"test: GUT shard(s) {', '.join(map(str, failed))} failed; logs in {GUT_OUT}")


def _gut_report(parts: list[Path], record: bool, expected: list[str] | None = None) -> None:
    """Merges the shards' JUnit files into build/gut/junit.xml, prints the
    slowest scripts and, with record, writes client/tests/durations.json.
    Fails when a script of `expected` ran no suite: GUT skips a test script
    that doesn't parse (an old name it uses) without failing the run."""
    import xml.etree.ElementTree as ET
    merged = ET.Element("testsuites")
    times: dict[str, float] = {}
    for part in parts:
        if not part.exists():
            print(f"test: no JUnit report {part.name} (the run stopped early)")
            continue
        for suite in ET.parse(part).getroot().iter("testsuite"):
            merged.append(suite)
            name = suite.get("name", "").removeprefix("res://").removeprefix("tests/")
            times[name] = times.get(name, 0.0) + float(suite.get("time") or 0)
    ET.ElementTree(merged).write(GUT_OUT / "junit.xml", encoding="utf-8", xml_declaration=True)
    slow = sorted(times.items(), key=lambda kv: -kv[1])[:8]
    if slow:
        print(f"test: {len(times)} scripts, {sum(times.values()):.0f} s in all; slowest: "
              + ", ".join(f"{n} {t:.1f} s" for n, t in slow))
    missing = [s for s in expected or [] if s.removeprefix("res://tests/") not in times]
    if missing and all(p.exists() for p in parts):
        sys.exit("test: these scripts never ran (a parse error? see the log above): " + ", ".join(missing))
    if record and times:
        GUT_DURATIONS.write_text(json.dumps({n: round(t, 1) for n, t in sorted(times.items())}, indent=1) + "\n")
        print(f"test: wrote {GUT_DURATIONS.relative_to(ROOT)}")


def test_py() -> None:
    """unittest for the generator kit (tools/gltfgen/tests), the packer
    (tools/pack/tests; its gltfpack test runs when GLTFPACK is set) and the
    docs check (tools/tests)."""
    ensure_gltfgen_deps()
    gen = ROOT / "tools" / "gltfgen"
    run(sys.executable, "-m", "unittest", "discover", "-s", gen / "tests", "-t", gen, cwd=gen,
        env={"WSD_BIN": str(wsd_bin())})
    packer = ROOT / "tools" / "pack"
    run(sys.executable, "-m", "unittest", "discover", "-s", packer / "tests", "-t", packer, cwd=packer)
    tools = ROOT / "tools"
    run(sys.executable, "-m", "unittest", "discover", "-s", tools / "tests", "-t", tools, cwd=tools)


def test_logic(city: bool = False) -> None:
    """Runs every space's logic scripts (samples/*/logic/tests/*.json) with
    `wsd logic test`, after generating the samples (their logic files are
    generated, not committed). With city, only Neon City's, which must have
    been generated already (`python3 samples/city/generate.py`: it is too
    big to build here)."""
    if not city:
        cmd_assets()
    run_logic_scripts(str(wsd_bin()), city=city)


def run_logic_scripts(wsd: str, city: bool = False) -> None:
    """Heavy samples' scripts (Neon City) run only with city, and then alone."""
    scripts = [p for p in sorted((ROOT / "samples").glob("*/logic/tests/*.json"))
               if (p.parent.parent.parent.name in HEAVY_SAMPLES) == city]
    if not scripts:
        sys.exit("no logic scripts under samples/*/logic/tests")
    if city and not (ROOT / "samples" / "city" / "logic" / "nav.json").exists():
        sys.exit("generate the city first: python3 samples/city/generate.py")
    for script in scripts:
        space = script.parent.parent.parent
        print(f"== {script.relative_to(ROOT)}")
        run(wsd, "logic", "test", str(space), str(script))


# Go tests that read the sample spaces carry this build tag, so `test go`
# (the server's own checks) never depends on samples/; `test samples` runs them.
SAMPLES_TAG = "samples"


def test_samples() -> None:
    """The sample spaces as a server reads them, after generating them:
    `wsd validate` on every sample and every packed copy in build/packed
    (from `pack`, when it ran), the Go tests tagged `samples`, and every
    space's logic scripts. The samples workflow runs it; server checks don't."""
    cmd_assets()
    wsd = str(wsd_bin())
    spaces = [p.parent for p in sorted((ROOT / "samples").glob("*/space.json")) if p.parent.name not in HEAVY_SAMPLES]
    spaces += [p.parent for p in sorted((BUILD / "packed").glob("*/space.json"))]
    run(wsd, "validate", *map(str, spaces))
    tagged = sorted({f.parent for f in SERVER.rglob("*_test.go")
                     if f"//go:build {SAMPLES_TAG}" in f.read_text(encoding="utf-8")})
    if tagged:
        need("go")
        run("go", "test", "-tags", SAMPLES_TAG, "-run", "^TestSample",
            *(f"./{d.relative_to(SERVER).as_posix()}" for d in tagged), cwd=SERVER)
    run_logic_scripts(wsd)


def cmd_test(what: str, race: bool, target: str, extra: list[str], shards: int = 1,
             shard: tuple[int, int] | None = None, record: bool = False, city: bool = False) -> None:
    if what in ("py", "all"):
        test_py()
    if what in ("go", "all"):
        test_go(race)
    if what == "logic":
        test_logic(city)
    if what in ("samples", "all"):
        test_samples()
    if what in ("core", "all"):
        test_core(target)
    if what in ("gut", "all"):
        test_gut(extra, shards, shard, record)


def cmd_fuzz(seconds: int) -> None:
    """Short libFuzzer run of every parser that reads untrusted input."""
    out = BUILD / "fuzz"
    env = {"CC": os.environ.get("CC", "clang"), "CXX": os.environ.get("CXX", "clang++")}
    run("cmake", "-S", NATIVE, "-B", out, "-G", "Ninja", "-DCMAKE_BUILD_TYPE=RelWithDebInfo",
        "-DWEBSPACE_BUILD_BINDINGS=OFF", "-DWEBSPACE_BUILD_TESTS=OFF", "-DWEBSPACE_FUZZ=ON",
        *compiler_cache(host_target()), env=env)
    run("cmake", "--build", out, "--parallel")
    # Every target runs even after one fails. A crashing input lands in
    # build/fuzz/crashes/<target>/ (CI uploads it): copy it into the target's
    # corpus folder with the fix, so it stays a regression test.
    crashes = out / "crashes"
    shutil.rmtree(crashes, ignore_errors=True)
    failed = []
    for corpus in sorted((NATIVE / "core" / "fuzz" / "corpus").iterdir()):
        target = f"fuzz_{corpus.name}"
        keep = crashes / target
        keep.mkdir(parents=True)
        with tempfile.TemporaryDirectory() as work:
            for f in corpus.iterdir():
                shutil.copy2(f, work)
            cmd = [str(out / "core" / "fuzz" / target), f"-max_total_time={seconds}",
                   f"-artifact_prefix={keep}{os.sep}", work]
            print("+", " ".join(cmd), flush=True)
            if subprocess.run(cmd).returncode != 0:
                failed.append(target)
        if not any(keep.iterdir()):
            keep.rmdir()
    if failed:
        sys.exit(f"fuzz: {', '.join(failed)} found crashing inputs; they are in {crashes}")


# --- compatibility (v0.2 M11.13) --------------------------------------------

# The last release (protocol 4: NPCs, prop sets, saved data, pane
# steppers; no canvases, procs or pieces). Phones run it until they update,
# so the new wsd and spaces must keep working for it, and the new app must
# keep working on its wsd.
COMPAT_OLD = "0.3.1"
COMPAT_DIR = ROOT / "tools" / "compat"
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
    port = _free_port()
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
        wsd = _start_wsd([new_wsd, "serve", "--config", config], base, log)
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
    port = _free_port()
    base = f"http://127.0.0.1:{port}"
    report = work / "old-server.json"
    report.unlink(missing_ok=True)
    with open(work / "wsd-old.log", "wb") as log:
        wsd = _start_wsd([old_wsd, "serve", "-dir", spaces, "-listen", f"127.0.0.1:{port}"], base, log)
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


def _free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def _start_wsd(cmd: list, base: str, log, space: str = "plaza", env: dict | None = None) -> subprocess.Popen:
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


# --- export -----------------------------------------------------------------


def app_version() -> str:
    """The app version, e.g. 0.1.0: WEBSPACE_VERSION (CI sets it from a v0.1.0
    tag) or the VERSION file."""
    v = os.environ.get("WEBSPACE_VERSION", "").strip().removeprefix("v") or (ROOT / "VERSION").read_text().strip()
    parts = v.split("-")[0].split(".")
    if len(parts) != 3 or not all(p.isdigit() for p in parts):
        sys.exit(f"version {v!r} is not MAJOR.MINOR.PATCH")
    return v


def cmd_version(check: bool, set_to: str | None, bump: str | None) -> None:
    if bump:
        set_to = next_version((ROOT / "VERSION").read_text().strip(), bump)
    if set_to:
        write_version(set_to)
        print(set_to)
        return
    v = app_version()
    file_v = (ROOT / "VERSION").read_text().strip()
    if check and v.split("-")[0] != file_v:
        sys.exit(f"tag version {v} does not match VERSION ({file_v}); bump VERSION first")
    print(v)


def next_version(v: str, part: str) -> str:
    """0.1.2 -> 0.1.3 (patch), 0.2.0 (minor) or 1.0.0 (major)."""
    major, minor, patch = (int(p) for p in v.split("-")[0].split("."))
    match part:
        case "major":
            return f"{major + 1}.0.0"
        case "minor":
            return f"{major}.{minor + 1}.0"
        case "patch":
            return f"{major}.{minor}.{patch + 1}"
    sys.exit(f"unknown version part {part!r}")


# Version fields kept in the repo; the numeric codes (Android versionCode, iOS
# CFBundleVersion) stay placeholders there and are computed on export.
VERSION_NAME_OPTIONS = ("version/name", "application/file_version", "application/product_version",
                        "application/short_version")


# wsd's copy of VERSION (`go generate ./internal/version` writes the same).
VERSION_GO = ROOT / "server" / "internal" / "version" / "version_gen.go"


def version_gen_go(v: str) -> str:
    """version_gen.go for `v`, byte for byte what server/internal/version/gen
    writes (tools/tests checks the two agree)."""
    return ("// Code generated by \"go generate\" from the repository's VERSION; DO NOT EDIT.\n\n"
            "package version\n\n"
            "// Repo is the repository's VERSION when this file was generated.\n"
            f'const Repo = "{v}"\n')


def write_version(v: str) -> None:
    """`version --set`: VERSION, wsd's version_gen.go, the project's
    config/version and the version names in every export preset, as one
    release bump changes them."""
    if not re.fullmatch(r"\d+\.\d+\.\d+", v):
        sys.exit(f"version {v!r} is not MAJOR.MINOR.PATCH")
    (ROOT / "VERSION").write_text(v + "\n")
    VERSION_GO.write_text(version_gen_go(v))
    project = CLIENT / "project.godot"
    project.write_text(re.sub(r'(?m)^config/version=.*$', f'config/version="{v}"', project.read_text()))
    names = {k: o for k, o in version_options(v).items() if k in VERSION_NAME_OPTIONS}
    presets = CLIENT / "export_presets.cfg"
    lines = presets.read_text().splitlines(keepends=True)
    section = ""
    for i, line in enumerate(lines):
        if line.startswith("["):
            section = line.strip()
        elif section.endswith('.options]') and line.split("=", 1)[0] in names:
            key = line.split("=", 1)[0]
            lines[i] = f"{key}={names[key]}\n"
    presets.write_text("".join(lines))


def version_code(v: str) -> int:
    """Android versionCode: grows with every release (0.1.0 -> 1000, 1.2.3 -> 1002003)."""
    major, minor, patch = (int(p) for p in v.split("-")[0].split("."))
    return major * 1_000_000 + minor * 1_000 + patch or 1


def version_options(v: str) -> dict[str, str]:
    """Every preset's version fields; options a preset lacks are skipped."""
    plain = v.split("-")[0]
    return {
        "version/name": f'"{v}"', "version/code": str(version_code(v)),  # Android
        "application/file_version": f'"{plain}.0"', "application/product_version": f'"{plain}.0"',  # Windows
        "application/short_version": f'"{plain}"', "application/version": f'"{version_code(v)}"',  # iOS
    }


def preset_overrides(preset: str, options: dict[str, str]) -> str | None:
    """Writes `options` into the [preset.N.options] section of `preset` and
    returns the old file text (None if nothing changed)."""
    path = CLIENT / "export_presets.cfg"
    text = path.read_text()
    lines = text.splitlines(keepends=True)
    section, name, changed = "", "", False
    names: dict[str, str] = {}
    for i, line in enumerate(lines):
        if line.startswith("["):
            section = line.strip()[1:-1]
            continue
        if line.startswith("name="):
            names[section] = line.split("=", 1)[1].strip().strip('"')
        key = line.split("=", 1)[0]
        base = section.removesuffix(".options")
        if section.endswith(".options") and names.get(base) == preset and key in options:
            lines[i] = f"{key}={options[key]}\n"
            changed = True
    if not changed:
        return None
    path.write_text("".join(lines))
    return text


# The app's own Java helpers (client/platform/android: IdentityVault, M15-B).
# javac and a zip make the AAR; Godot's Gradle build dexes it (the export
# plugin lists it in _get_android_libraries). No Gradle project of our own.
ANDROID_JAVA_SRC = CLIENT / "platform" / "android"
ANDROID_AAR = CLIENT / "addons" / "webspace_export" / "android" / "webspace-platform.aar"
ANDROID_JAVA_CLASSES = ("io/github/josephlee222/webspace/platform/IdentityVault",)


def android_jar() -> Path:
    """android.jar to compile against: WEBSPACE_ANDROID_JAR, else the newest
    platform in ANDROID_HOME (or ANDROID_SDK_ROOT)."""
    if os.environ.get("WEBSPACE_ANDROID_JAR"):
        return Path(os.environ["WEBSPACE_ANDROID_JAR"])
    sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT") or ""
    jars = sorted(Path(sdk, "platforms").glob("android-*/android.jar"),
                  key=lambda j: [int(n) for n in re.findall(r"\d+", j.parent.name)]) if sdk else []
    if not jars:
        sys.exit("android.jar not found: install an Android platform (sdkmanager \"platforms;android-36\") "
                 "or set WEBSPACE_ANDROID_JAR")
    return jars[-1]


def android_platform_aar() -> Path:
    """Compiles client/platform/android into ANDROID_AAR (classes.jar, the
    library manifest and its keep rules)."""
    javac = shutil.which("javac", path=str(Path(os.environ["JAVA_HOME"], "bin")) if os.environ.get("JAVA_HOME") else None) \
        or shutil.which("javac")
    if not javac:
        sys.exit("javac not found (install a JDK 17+ or set JAVA_HOME)")
    sources = sorted(str(f) for f in (ANDROID_JAVA_SRC / "src").rglob("*.java"))
    with tempfile.TemporaryDirectory() as tmp:
        classes = Path(tmp, "classes")
        run(javac, "--release", "11", "-Xlint:all", "-Werror", "-cp", str(android_jar()), "-d", str(classes), *sources)
        jar = io.BytesIO()
        with zipfile.ZipFile(jar, "w", zipfile.ZIP_DEFLATED) as z:
            for f in sorted(classes.rglob("*.class")):
                z.write(f, f.relative_to(classes).as_posix())
        ANDROID_AAR.parent.mkdir(parents=True, exist_ok=True)
        (ANDROID_AAR.parent / ".gdignore").touch()  # not a Godot resource
        with zipfile.ZipFile(ANDROID_AAR, "w", zipfile.ZIP_DEFLATED) as aar:
            aar.write(ANDROID_JAVA_SRC / "AndroidManifest.xml", "AndroidManifest.xml")
            aar.write(ANDROID_JAVA_SRC / "proguard.txt", "proguard.txt")
            aar.writestr("classes.jar", jar.getvalue())
            aar.writestr("R.txt", "")
    print(f"built {ANDROID_AAR.relative_to(ROOT)}")
    return ANDROID_AAR


def check_android_classes(package: Path) -> None:
    """Fails when the exported APK/AAB lacks the app's Java helpers (the
    Gradle build would otherwise drop them without a word)."""
    with zipfile.ZipFile(package) as z:
        dex = b"".join(z.read(n) for n in z.namelist() if re.fullmatch(r"(base/dex/)?classes\d*\.dex", n))
    missing = [c for c in ANDROID_JAVA_CLASSES if f"L{c};".encode() not in dex]
    if missing:
        sys.exit(f"{package.name} lacks {', '.join(missing)}: is the webspace_export plugin enabled?")


def cmd_export(name: str, release: bool, skip_native: bool) -> None:
    preset, lib, out = EXPORTS[name]
    if not skip_native:
        cmd_native(lib, release)
    cmd_assets()
    bundle_sample(packed=True)
    if preset.startswith("Android"):
        android_platform_aar()
    g = import_client()
    dest = ROOT / "export" / out
    dest.parent.mkdir(parents=True, exist_ok=True)
    mode = "--export-release" if release else "--export-debug"
    options = version_options(app_version()) | EXPORT_OVERRIDES.get(name, {})
    if release and preset == "Android" and not all(os.environ.get(k) for k in ANDROID_KEYSTORE_ENV):
        # Without the release keystore (CI secrets) the build still runs, but
        # unsigned: fine for checking, not for installing or uploading.
        print("note: no release keystore (GODOT_ANDROID_KEYSTORE_RELEASE_*), exporting unsigned")
        options["package/signed"] = "false"
    # Godot exits 0 on some export failures, so check its log too.
    editor = export_editor(name, g)
    old = preset_overrides(preset, options)
    project = CLIENT / "project.godot"
    old_project = project.read_text()
    project.write_text(re.sub(r'(?m)^config/version=.*$', f'config/version="{app_version()}"', old_project))
    try:
        p = subprocess.run([*editor, mode, preset, dest], capture_output=True, text=True)
    finally:
        project.write_text(old_project)
        if old is not None:
            (CLIENT / "export_presets.cfg").write_text(old)
    log = p.stdout + p.stderr
    print(log)
    if p.returncode != 0 or "ERROR: Project export for preset" in log or "FAILURE: Build failed" in log:
        sys.exit(f"export of {preset} failed")
    if "--headless" not in editor and "Baking shaders" not in log:
        sys.exit(f"export of {preset}: the shader baker did not run")
    if preset.startswith("Android"):
        check_android_classes(dest)
    print(f"exported {dest}")


def export_editor(name: str, g: str) -> list[str]:
    """Godot command line for an export. Headless Godot has no RenderingDevice,
    so it cannot bake shaders: where baking is possible, run on a (virtual)
    display with Vulkan instead. Set WEBSPACE_NO_BAKE=1 to skip baking."""
    renderer = BAKE_RENDERER.get(name)
    if renderer is None or os.environ.get("WEBSPACE_NO_BAKE"):
        return [g, "--headless", "--path", str(CLIENT)]
    cmd = [g, "--path", str(CLIENT), "--rendering-driver", "vulkan", "--rendering-method", renderer]
    if platform.system() == "Linux" and not os.environ.get("DISPLAY"):
        if not shutil.which("xvfb-run") or not list(Path("/usr/share/vulkan/icd.d").glob("*.json")):
            print("note: shaders are not baked (needs xvfb-run and a Vulkan driver, e.g. mesa-vulkan-drivers)")
            return [g, "--headless", "--path", str(CLIENT)]
        cmd = ["xvfb-run", "-a", *cmd]
    return cmd


# --- Android smoke test -----------------------------------------------------

ANDROID_PACKAGE = "io.github.josephlee222.webspace"
ANDROID_ACTIVITY = "com.godot.game.GodotApp"
# Lines the app prints, and log lines that fail the run.
SMOKE_READY = "webspace: space ready"
SMOKE_FIRST_FRAME = "webspace: first frame"
SMOKE_FATAL = ("GDExtension", "SCRIPT ERROR", "FATAL EXCEPTION", "Can't open dynamic library")  # Vulkan failing is fine: Godot falls back to OpenGL


def launcher_activity(adb: str) -> str:
    """The exported launcher activity (package/class) as the device resolves
    it; Godot's own activity is not exported, so `am start` from the shell
    must go through the launcher entry."""
    out = subprocess.run([adb, "shell", "cmd", "package", "resolve-activity", "--brief",
                          "-a", "android.intent.action.MAIN", "-c", "android.intent.category.LAUNCHER",
                          ANDROID_PACKAGE], capture_output=True, text=True, errors="replace").stdout
    lines = [line.strip() for line in out.splitlines() if "/" in line]
    component = lines[-1] if lines else f"{ANDROID_PACKAGE}/{ANDROID_ACTIVITY}"
    print(f"launcher activity: {component}")
    return component


def cmd_smoke(apk: Path, timeout: int, shot: Path) -> None:
    """Installs the APK on the running emulator or device, opens the bundled
    plaza, waits for it, takes a screenshot and fails on native or script
    errors in logcat (Android review C2)."""
    adb = os.environ.get("ADB") or need("adb")
    run(adb, "wait-for-device")
    run(adb, "install", "-r", "-g", apk)
    # A freshly booted emulator is still delivering the install's package
    # broadcasts; an app started before they settle can be torn down during
    # engine setup. Wait for the broadcast queues (Android 12+; older
    # devices ignore it).
    try:
        subprocess.run([adb, "shell", "am", "wait-for-broadcast-idle"], capture_output=True, timeout=120)
    except subprocess.TimeoutExpired:
        print("note: broadcasts still busy after 120 s; starting anyway")
    run(adb, "logcat", "-c")
    run(adb, "shell", "am", "force-stop", ANDROID_PACKAGE)
    # The android-emulator preset opens the plaza through its command_line/
    # extra_args: Android drops command-line extras sent to exported
    # activities, so `am start --esa` can't pass them.
    activity = launcher_activity(adb)
    run(adb, "shell", "am", "start", "-W", "-n", activity)
    deadline = time.monotonic() + timeout
    log = ""
    relaunches = 0
    while time.monotonic() < deadline:
        time.sleep(3)
        alive = subprocess.run([adb, "shell", "pidof", ANDROID_PACKAGE], capture_output=True, text=True).stdout.strip()
        log = subprocess.run([adb, "logcat", "-d", "-v", "brief"], capture_output=True, text=True,
                             errors="replace").stdout
        app = [line for line in log.splitlines() if "godot" in line.lower() or "webspace" in line.lower()]
        bad = [line for line in app if any(f in line for f in SMOKE_FATAL) and "ERROR" in line.upper()]
        if bad or "FATAL EXCEPTION" in log:
            print("\n".join(app[-200:]))
            sys.exit("smoke test: errors in logcat:\n" + "\n".join(bad[:20]))
        if SMOKE_READY in log:
            break
        if not alive:
            # Ended without a crash in the log (a crash fails above): the
            # system closed it. Start it again, at most twice.
            if relaunches == 2:
                print("\n".join(app[-200:]))
                sys.exit("smoke test: the app keeps closing before the plaza opens")
            relaunches += 1
            print(f"note: the app closed before the plaza opened; starting it again ({relaunches}/2)")
            run(adb, "shell", "am", "start", "-W", "-n", activity)
    shot.parent.mkdir(parents=True, exist_ok=True)
    with open(shot, "wb") as f:
        subprocess.run([adb, "exec-out", "screencap", "-p"], stdout=f)
    app = [line for line in log.splitlines() if "godot" in line.lower() or "webspace" in line.lower()]
    print("\n".join(app[-200:]))
    if SMOKE_READY not in log:
        sys.exit(f"smoke test: the plaza did not open within {timeout} s")
    first = [line for line in app if SMOKE_FIRST_FRAME in line]
    print(first[0] if first else "note: no first-frame time in the log")
    print(f"smoke test passed; screenshot {shot}")


# --- server -----------------------------------------------------------------


def version() -> str:
    """wsd's version (0.4.0 R.6): WEBSPACE_VERSION on release builds, VERSION
    when HEAD is that release's tag, otherwise VERSION + "-dev" with the
    commit beside it ("0.4.0-dev+3f2a1bc"), never a bare commit hash."""
    release = os.environ.get("WEBSPACE_VERSION", "").strip().removeprefix("v")
    if release:
        return release
    return dev_version((ROOT / "VERSION").read_text().strip(), git_out("describe", "--exact-match", "--tags", "HEAD"),
                       git_out("rev-parse", "--short=7", "HEAD"), bool(git_out("status", "--porcelain", "--untracked-files=no")))


def git_out(*args: str) -> str:
    """git's output in the repository, "" when git or the repository is missing."""
    try:
        p = subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True)
    except OSError:
        return ""
    return p.stdout.strip() if p.returncode == 0 else ""


def dev_version(v: str, tag: str, commit: str, dirty: bool) -> str:
    """The version of a build from VERSION `v` at a commit: `v` itself on its
    release tag (v<v>), else <v>-dev+<commit>[.dirty] (SemVer build metadata)."""
    if tag == "v" + v and not dirty:
        return v
    meta = ".".join(p for p in (commit, "dirty" if dirty else "") if p)
    return f"{v}-dev+{meta}" if meta else f"{v}-dev"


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


def make_executable(path: Path) -> None:
    """CI artifacts come back without the executable bit, and go build -o
    writes over an existing file keeping its mode, so a wsd restored from
    an artifact stays unrunnable after a fresh build too."""
    if os.name != "nt" and path.is_file() and not os.access(path, os.X_OK):
        path.chmod(path.stat().st_mode | 0o111)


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


# --- load tests -------------------------------------------------------------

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
    port = _free_port()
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
        p = _start_wsd([wsd, "serve", "--config", config], base, log, space=name, env={"GOMAXPROCS": "2"})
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


def link_tree(src: Path, dst: Path) -> None:
    """Copies a folder that will only be read: hard links where the disk
    allows, so a city of hundreds of MB takes no time or space."""
    def link(a: str, b: str) -> None:
        try:
            os.link(a, b)
        except OSError:
            shutil.copy2(a, b)

    shutil.copytree(src, dst, copy_function=link)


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


# --- proto ------------------------------------------------------------------


def flatc() -> Path:
    if os.environ.get("FLATC"):
        return Path(os.environ["FLATC"])
    asset = {
        "Linux": "Linux.flatc.binary.g++-13.zip",
        "Darwin": "Mac.flatc.binary.zip",
        "Windows": "Windows.flatc.binary.zip",
    }.get(platform.system())
    if asset is None:
        sys.exit(f"no prebuilt flatc for {platform.system()}; set FLATC")
    cache = tool_cache(f"flatc-{FLATC_VERSION}")
    exe = cache / ("flatc" + EXE)
    if not exe.exists():
        url = f"https://github.com/google/flatbuffers/releases/download/v{FLATC_VERSION}/{asset}"
        zipfile.ZipFile(io.BytesIO(fetch(url))).extractall(cache)
        exe.chmod(exe.stat().st_mode | stat.S_IXUSR)
    have = subprocess.run([exe, "--version"], capture_output=True, text=True).stdout.split()[-1]
    if have != FLATC_VERSION:
        sys.exit(f"flatc {have} found, need {FLATC_VERSION}")
    return exe


def generate_proto(root: Path) -> None:
    f = flatc()
    schema = ROOT / "proto" / "webspace.fbs"
    run(f, "--go", "--go-namespace", "wsproto", "-o", root / "server" / "proto", schema)
    run("gofmt", "-w", root / "server" / "proto" / "wsproto")
    run(f, "--cpp", "--scoped-enums", "--cpp-std", "c++17", "-o", root / "proto" / "cpp" / "include" / "webspace" / "proto",
        schema)
    generate_contract(root)


def generate_contract(root: Path) -> None:
    """Writes what proto/contract.json holds, for every language and into
    the JSON schemas."""
    sys.path.insert(0, str(ROOT / "tools"))
    import contractgen

    try:
        files = contractgen.files(ROOT)
    except contractgen.ContractError as e:
        sys.exit(f"{contractgen.SOURCE}: {e}")
    for path, text in files.items():
        (root / path).parent.mkdir(parents=True, exist_ok=True)
        (root / path).write_text(text, encoding="utf-8", newline="\n")
    run("gofmt", "-w", root / contractgen.GO)


def cmd_proto(check: bool) -> None:
    if not check:
        generate_proto(ROOT)
        return
    with tempfile.TemporaryDirectory() as tmp:
        generate_proto(Path(tmp))
        wsproto = Path("server/proto/wsproto")
        pairs = [(p, ROOT / wsproto / p.name) for p in (Path(tmp) / wsproto).rglob("*.go")]
        # Only the generated header: hand-written headers (quant.hpp) live beside it.
        header = Path("proto/cpp/include/webspace/proto/webspace_generated.h")
        pairs.append((Path(tmp) / header, ROOT / header))
        import contractgen
        pairs += [(Path(tmp) / p, ROOT / p) for p in contractgen.files(ROOT)]
        have = {p for p in (ROOT / wsproto).rglob("*.go")}
        stale = [str(b.relative_to(ROOT)) for a, b in pairs if not b.exists() or a.read_bytes() != b.read_bytes()]
        stale += [str(p.relative_to(ROOT)) for p in have - {b for _, b in pairs}]
        if stale:
            sys.exit("generated protocol code is out of date (run: python tools/build.py proto):\n  " + "\n  ".join(stale))
    print("generated protocol code is up to date")


# --- pack -------------------------------------------------------------------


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


def gltfpack() -> str:
    """The pinned gltfpack (set GLTFPACK to use another binary). Hosts with
    no release binary build it from the pinned sources once."""
    if os.environ.get("GLTFPACK"):
        return os.environ["GLTFPACK"]
    asset, sha = GLTFPACK_ZIPS.get(platform.system(), (None, None))
    if asset is None or (platform.machine().lower() not in ("x86_64", "amd64") and platform.system() != "Darwin"):
        return gltfpack_from_source()
    cache = tool_cache(f"gltfpack-{GLTFPACK_VERSION}")
    exe = cache / ("gltfpack" + EXE)
    if not exe.exists():
        url = f"https://github.com/zeux/meshoptimizer/releases/download/v{GLTFPACK_VERSION}/{asset}"
        data = fetch(url)
        if hashlib.sha256(data).hexdigest() != sha:
            sys.exit(f"{asset}: sha256 mismatch")
        zipfile.ZipFile(io.BytesIO(data)).extractall(cache)
        exe.chmod(exe.stat().st_mode | stat.S_IXUSR)
    return str(exe)


def gltfpack_from_source() -> str:
    """Builds the pinned gltfpack with git, CMake and the host's C++
    compiler into the tool cache (a few minutes, once)."""
    cache = tool_cache(f"gltfpack-{GLTFPACK_VERSION}-{GLTFPACK_MESHOPT_COMMIT[:7]}-src")
    exe = cache / "out" / ("gltfpack" + EXE)
    if exe.exists():
        return str(exe)
    for tool in ("git", "cmake"):
        if not shutil.which(tool):
            sys.exit(f"no prebuilt gltfpack for {platform.system()} {platform.machine()}: install {tool} to build it, or set GLTFPACK")
    print(f"building gltfpack {GLTFPACK_VERSION} from source into {cache}")
    shutil.rmtree(cache, ignore_errors=True)
    cache.mkdir(parents=True)
    for name, url, commit in (("meshoptimizer", "https://github.com/zeux/meshoptimizer.git", GLTFPACK_MESHOPT_COMMIT),
                              ("basis_universal", "https://github.com/zeux/basis_universal.git", GLTFPACK_BASISU_COMMIT)):
        run("git", "init", "-q", name, cwd=cache)
        run("git", "-C", name, "fetch", "-q", "--depth", "1", url, commit, cwd=cache)
        run("git", "-C", name, "checkout", "-q", "FETCH_HEAD", cwd=cache)
    run("cmake", "-S", "meshoptimizer", "-B", "out", "-DCMAKE_BUILD_TYPE=Release", "-DMESHOPT_BUILD_GLTFPACK=ON",
        f"-DMESHOPT_GLTFPACK_BASISU_PATH={cache / 'basis_universal'}", cwd=cache)
    run("cmake", "--build", "out", "--config", "Release", "--target", "gltfpack", "-j", str(os.cpu_count() or 2), cwd=cache)
    if not exe.exists():
        sys.exit(f"gltfpack build finished without {exe}")
    return str(exe)


def cmd_pack(spaces: list[Path], out: Path) -> None:
    """tools/pack/pack.py on each space folder (default: the samples)."""
    spec = importlib.util.spec_from_file_location("webspace_pack", ROOT / "tools" / "pack" / "pack.py")
    pack = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(pack)
    if not spaces:
        spaces = sorted(p.parent for p in (ROOT / "samples").glob("*/space.json") if p.parent.name not in HEAVY_SAMPLES)
    exe = gltfpack()
    for space in spaces:
        dest = out / space.resolve().name
        try:
            for url, before, after in pack.pack_space(space, dest, exe):
                print(f"packed {dest / url}: {before} -> {after} bytes ({after * 100 // max(before, 1)}%)")
        except pack.PackError as e:
            sys.exit(f"pack {space}: {e}")


def cmd_theme() -> None:
    """Saves ThemeBuilder's dark output as the project theme (test_ui_tokens checks it)."""
    g = import_client()
    run(g, "--headless", "--path", CLIENT, "-s", "res://ui/save_theme.gd")
    print("wrote client/ui/theme.tres")


def cmd_gallery(out: Path) -> None:
    """Renders the UI kit gallery at phone and desktop sizes, UI size 0.8 and
    1.5 and every theme into OUT, and fails on touch-size, clipped-text,
    accessible-name or focus problems (UiAudit, UI kit K3). Needs a display:
    on Linux without one it runs under xvfb-run with the OpenGL renderer."""
    g = import_client()
    out = out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    cmd = [g, "--path", str(CLIENT), "--rendering-driver", "opengl3", "res://ui/gallery/gallery.tscn",
           "--", f"--shots={out}"]
    run(*_xvfb(cmd, "gallery"))
    print(f"gallery screenshots in {out}")


def _xvfb(cmd: list[str], what: str) -> list[str]:
    """Wraps a Godot command that needs a display in xvfb-run on Linux CI."""
    if platform.system() == "Linux" and not os.environ.get("DISPLAY"):
        if not shutil.which("xvfb-run"):
            sys.exit(f"{what}: needs a display; install xvfb (xvfb-run)")
        return ["xvfb-run", "-a", "-s", "-screen 0 1920x1080x24", *cmd]
    return cmd


SCREENS_BASELINE = CLIENT / "tests" / "screens" / "baseline"


def shot_people(items: list[str]) -> dict[str, list[str]]:
    """--people SPACE:VIEW items as {space: [view, ...]}."""
    views: dict[str, list[str]] = {}
    for item in items:
        space, _, view = item.partition(":")
        if not space or not view or ":" in view:
            sys.exit(f"shots: --people wants SPACE:VIEW, like plaza:lobby (got {item!r})")
        views.setdefault(space, []).append(view)
    return views


def cmd_shots(spaces: list[str], out: Path, size: str, thumbnails: bool = False, hours: str = "",
              people: list[str] | None = None) -> None:
    """Pictures of sample spaces from the cameras their generators list
    (SpaceScene.view), rendered by the app's own loader and lighting with
    the Mobile renderer (Vulkan), plus stats.json with triangles and draw
    calls per view. Needs the host library (build.py native) and, on Linux
    without a display, xvfb-run and a Vulkan driver (mesa-vulkan-drivers).
    --thumbnails also saves each space's first view as <space>/thumbnail.png
    (320 x 180, plain git), which its space.json then lists (v0.2 M7.20).
    --hours 13,18.5,0 renders a space with a skybox at those hours of the day
    (views named <view>-h18_5), as a timed sky shows them (v0.2 M8.6).
    --people plaza:lobby renders that view again with the built-in avatars
    in front of the camera, near (<view>-people) and with their far copies
    (<view>-people-far) (v0.3.1 M19.36)."""
    ensure_gltfgen_deps()
    lib = list((CLIENT / "bin").glob("libwebspace.*template_debug*")) + list((CLIENT / "bin").glob("webspace.*.dll"))
    if not lib:
        sys.exit("shots: build the library first (python tools/build.py native)")
    width, height = (int(v) for v in size.lower().split("x"))
    people_views = shot_people(people or [])
    names = spaces or [p.parent.name for p in sorted([*(ROOT / "samples").glob("*/generate.py"),
                                                      *(ROOT / "samples").glob("*/voxspace.json")])
                       if p.parent.name not in HEAVY_SAMPLES]
    out.mkdir(parents=True, exist_ok=True)
    g = import_client()
    script = ROOT / "tools" / "shots" / "shots.gd"
    for name in names:
        folder = _space_folder(name)
        if (folder / "generate.py").exists():
            run(sys.executable, folder / "generate.py")
        elif (folder / "voxspace.json").exists():
            run(wsd_bin(), "build", folder)
        elif not (folder / "space.json").exists():  # a built space (the neon test corner) is shot as it is
            sys.exit(f"shots: {name} is neither a sample space nor a folder with generate.py, voxspace.json "
                     "or a built space.json")
        views = folder / "views.json"
        if not views.exists():
            print(f"shots: {name} lists no views (SpaceScene.view); skipped")
            continue
        cmd = [g, "--path", str(CLIENT), "--rendering-driver", "vulkan", "--rendering-method", "mobile",
               "-s", str(script), "--", str(views), str(folder), str(out.resolve()), str(width), str(height)]
        if thumbnails:
            cmd.append(str((folder / "thumbnail.png").resolve()))
        if hours:
            cmd.append(f"hours={hours}")
        if name in people_views:
            cmd.append("people=" + ",".join(people_views[name]))
        run(*_xvfb(cmd, "shots"))
        if thumbnails:  # space.json lists the new thumbnail
            if (folder / "generate.py").exists():
                run(sys.executable, folder / "generate.py")
            else:
                run(wsd_bin(), "build", folder)
    print(f"shots: pictures in {out}")


PORTRAITS = CLIENT / "avatar" / "portraits"


def cmd_portraits(size: int) -> None:
    """Renders the built-in avatars' portraits (head and shoulders, clear
    background) into client/avatar/portraits/<name>.png for Settings > You
    (v0.2 M7.22). Plain git, like the icons; run it again when an avatar
    changes. Needs xvfb-run and a Vulkan driver on Linux without a display."""
    run(sys.executable, CLIENT / "avatar" / "models" / "generate.py")
    g = import_client()
    PORTRAITS.mkdir(parents=True, exist_ok=True)
    cmd = [g, "--path", str(CLIENT), "--rendering-driver", "vulkan", "--rendering-method", "mobile",
           "-s", str(ROOT / "tools" / "shots" / "portraits.gd"), "--", str(PORTRAITS), str(size)]
    run(*_xvfb(cmd, "portraits"))
    import_client()  # the new pictures' .import files


def cmd_screens(out: Path, update: bool, only: str | None, shards: int = 1, motion: bool = False) -> None:
    """Renders every screen fixture state (client/tests/screens) and compares
    each picture with its baseline; writes OUT/report.html. --update copies
    the new pictures over the baselines instead of failing (docs/ui.md,
    Checks). --shards N renders in N processes at once (each its own xvfb
    display and user:// folder), every Nth state each. --motion renders the
    motion strips (ScreenFixtures.MOTIONS, baselines motion-*.png) instead."""
    cmd_assets()  # the in-space states load the plaza
    g = import_client()
    out = out.resolve()
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    base = [g, "--path", str(CLIENT), "--rendering-driver", "opengl3", "res://tests/screens/catalog.tscn",
            "--", f"--out={out}", f"--baseline={SCREENS_BASELINE}"]
    if only:
        base.append(f"--only={only}")
    if motion:
        base.append("--motion")
    shards = max(shards, 1)
    if shards == 1:
        cmd = _xvfb(base, "screens")
        print("+", " ".join(cmd), flush=True)
        code = subprocess.run(cmd).returncode
        results_file = out / "results.json"
        if not results_file.exists():
            sys.exit(f"screens: the catalog stopped before writing results (exit {code})")
        data = json.loads(results_file.read_text())
    else:
        procs = []
        for k in range(1, shards + 1):
            home = out / f"shard-{k}"
            env = {**os.environ, "XDG_DATA_HOME": str(home / "data"), "XDG_CACHE_HOME": str(home / "cache"),
                   "APPDATA": str(home / "data"), "LOCALAPPDATA": str(home / "cache")}
            if platform.system() == "Darwin":
                env["HOME"] = str(home)
            for d in ("data", "cache"):
                (home / d).mkdir(parents=True, exist_ok=True)
            cmd = _xvfb([*base, f"--shard={k}/{shards}"], "screens")
            print("+", " ".join(cmd), flush=True)
            log = open(out / f"shard-{k}.log", "w", encoding="utf-8")
            procs.append((k, subprocess.Popen(cmd, cwd=ROOT, env=env, stdout=log, stderr=subprocess.STDOUT), log))
        code = 0
        data = {"results": []}
        for k, proc, log in procs:
            c = proc.wait()
            log.close()
            print(f"\n===== screens shard {k}/{shards} (exit {c}) =====", flush=True)
            sys.stdout.write((out / f"shard-{k}.log").read_text(encoding="utf-8", errors="replace"))
            part = out / f"results-{k}.json"
            if not part.exists():
                sys.exit(f"screens: shard {k} stopped before writing results (exit {c})")
            d = json.loads(part.read_text())
            data = {**d, "results": data["results"] + d["results"]}
            code = code or c
        if not only:  # baselines that no state renders any more (one shard can't tell)
            made = {r["name"] for r in data["results"]}
            for png in sorted(SCREENS_BASELINE.glob("*.png")):
                if png.stem not in made and png.stem.startswith("motion-") == motion:
                    data["results"].append({"name": png.stem, "status": "missing", "changed": 0.0, "audit": []})
                    print(f"{png.stem:<60} missing (no fixture renders it any more)")
                    code = code or 1
        (out / "results.json").write_text(json.dumps(data, indent="\t"))
    results = data["results"]
    bad = [r for r in results if r["status"] != "same"]
    write_screens_report(out, data)
    if update:
        SCREENS_BASELINE.mkdir(parents=True, exist_ok=True)
        for r in bad:
            dest = SCREENS_BASELINE / f"{r['name']}.png"
            if r["status"] == "missing":
                dest.unlink(missing_ok=True)
                print(f"removed baseline {dest.name}")
            else:
                shutil.copy2(out / "shots" / f"{r['name']}.png", dest)
                print(f"updated baseline {dest.name} ({r['status']})")
        print(f"screens: {len(results)} pictures, {len(bad)} baselines written; report: {out / 'report.html'}")
        return
    print(f"screens: {len(results)} pictures, {len(bad)} not matching; report: {out / 'report.html'}")
    if bad:
        sys.exit("screens: pictures changed. If that was intended, run: python tools/build.py screens --update")
    if code != 0:
        sys.exit(f"screens: the catalog failed (exit {code})")


def write_screens_report(out: Path, data: dict) -> None:
    """report.html: every picture that differs from its baseline, with the
    baseline, the new picture and the changed pixels side by side."""
    from html import escape
    results = data["results"]
    bad = [r for r in results if r["status"] != "same"]
    (out / "baseline").mkdir(exist_ok=True)
    for r in bad:
        src = SCREENS_BASELINE / f"{r['name']}.png"
        if src.exists():
            shutil.copy2(src, out / "baseline" / src.name)
    words = {"changed": "changed", "new": "no baseline yet", "size": "different size", "missing": "no fixture renders it"}
    rows = []
    for r in bad:
        n = escape(r["name"])
        pct = f" · {r['changed'] * 100:.2f}% of pixels" if r["status"] == "changed" else ""
        imgs = []
        for folder, label in (("baseline", "Baseline"), ("shots", "This build"), ("diff", "Changed pixels")):
            if (out / folder / f"{r['name']}.png").exists():
                imgs.append(f'<figure><img src="{folder}/{n}.png" alt="{label}"><figcaption>{label}</figcaption></figure>')
        rows.append(f'<article><h2>{n}</h2><p>{escape(words.get(r["status"], r["status"]))}{pct}</p>'
                    f'<div class="trio">{"".join(imgs)}</div></article>')
    audits = [(r["name"], p) for r in results for p in r.get("audit", [])]
    audit_html = "".join(f"<li><code>{escape(n)}</code> {escape(p)}</li>" for n, p in audits)
    html = f"""<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>Screen check</title>
<style>body{{font:15px/1.5 system-ui,sans-serif;margin:0;padding:24px;background:#0f1420;color:#e8ecf3}}
h1{{margin:0 0 4px}}article{{background:#1a2130;border-radius:12px;padding:16px;margin:16px 0}}
h2{{font-size:15px;margin:0}}p{{color:#9aa4b5;margin:4px 0 12px}}.trio{{display:flex;gap:12px;flex-wrap:wrap}}
figure{{margin:0}}img{{max-width:min(420px,100%);border-radius:8px;display:block}}figcaption{{color:#9aa4b5;font-size:13px}}
code{{color:#8ab8ff}}</style></head><body>
<h1>Screen check</h1><p>{len(results)} pictures, {len(bad)} not matching their baselines
(a pixel counts when a channel moves more than {data['channel_tolerance']}; a picture fails above
{data['max_changed'] * 100:.1f}% changed). Intended? Run <code>python tools/build.py screens --update</code>
and commit the new baselines.</p>{''.join(rows)}
<h2>UiAudit notes ({len(audits)})</h2><ul>{audit_html}</ul></body></html>"""
    (out / "report.html").write_text(html)


def cmd_lint() -> None:
    """gdlint (gdtoolkit, tools/requirements.txt) and the UI structure rules
    (UiLint, ArchLint, StringLint and a current translation template) over
    the client's scripts."""
    if not shutil.which("gdlint"):
        sys.exit("gdlint is not on PATH: pip install -r tools/requirements.txt")
    run("gdlint", ".", COMPAT_DIR, cwd=CLIENT)  # the compatibility test runs in an old checkout
    g = import_client()
    run(g, "--headless", "--path", CLIENT, "-s", "res://tests/screens/lint.gd")


def cmd_strings(update: bool) -> None:
    """Writes the translation template client/i18n/messages.pot from the UI
    scripts (--update), or fails while it is stale (UI structure plan, S6;
    docs/ui.md, Text and translation). `lint` checks it too."""
    g = import_client()
    cmd = [g, "--headless", "--path", str(CLIENT), "-s", "res://tests/screens/strings.gd"]
    if update:
        cmd += ["--", "--update"]
    run(*cmd)


NEW_SCREEN_VIEW = """class_name {cls}Screen
extends Screen
## {title} (TODO: what it shows and when it opens). Opened with
## Router.open(&"{name}"); its data and actions are in {cls}Model.


func make_model() -> ScreenModel:
	return {cls}Model.new()


func build() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(B.scrim(close))
	add_child(B.center(B.card(B.pad(&"Pad20", B.vbox(&"", [Text.title("{title}")])))))
	Bind.on(self, model.changed, _render)


func enter(_args: Dictionary) -> void:
	_render()


func _render() -> void:
	pass
"""

NEW_SCREEN_MODEL = """class_name {cls}Model
extends ScreenModel
## {title}'s data and actions. Get services from Services, and call
## notify_changed() after every change.
"""

NEW_SCREEN_TEST = """extends GutTest
## {title} screen.


func test_{name}_opens_and_closes() -> void:
	var host := Control.new()
	host.size = Vector2(1280, 720)
	add_child_autofree(host)
	Router.mount(host)
	var screen := Router.open(&"{name}")
	assert_true(screen is {cls}Screen)
	assert_true(Router.back(), "Back closes it")
	assert_false(Router.is_open(&"{name}"))
	Router.reset()
"""

ROUTES_MARK = "\t# new-screen adds routes above this line"


def cmd_new_screen(name: str, layer: str) -> None:
    """Scaffolds a screen (docs/ui.md, Adding a screen): view, model, route
    and a test."""
    if not re.fullmatch(r"[a-z][a-z0-9_]*", name):
        sys.exit("name: lower_snake_case, like bookmarks or space_info")
    cls = "".join(w.capitalize() for w in name.split("_"))
    title = name.replace("_", " ").capitalize()
    folder = CLIENT / "screens" / name
    if folder.exists():
        sys.exit(f"{folder} exists")
    routes = CLIENT / "app" / "routes.gd"
    text = routes.read_text()
    if ROUTES_MARK not in text:
        sys.exit(f"{routes}: the line '{ROUTES_MARK.strip()}' is missing")
    folder.mkdir(parents=True)
    fields = {"cls": cls, "name": name, "title": title}
    (folder / f"{name}_screen.gd").write_text(NEW_SCREEN_VIEW.format(**fields))
    (folder / f"{name}_model.gd").write_text(NEW_SCREEN_MODEL.format(**fields))
    (CLIENT / "tests" / f"test_{name}_screen.gd").write_text(NEW_SCREEN_TEST.format(**fields))
    route = (
        f'\t&"{name}": {{\n'
        f'\t\tscreen = "res://screens/{name}/{name}_screen.gd",\n'
        f'\t\tmodel = "res://screens/{name}/{name}_model.gd",\n'
        f'\t\tlayer = &"{layer}",\n'
        f"\t}},\n"
    )
    routes.write_text(text.replace(ROUTES_MARK, route + ROUTES_MARK))
    print(f"screens/{name}/{name}_screen.gd, {name}_model.gd, tests/test_{name}_screen.gd and a route in app/routes.gd")
    print(f'open it with Router.open(&"{name}"); then: python tools/build.py lint')


# --- release packaging (plan M6.7) -------------------------------------------


def zip_dir(src: Path, dest: Path, root_name: str) -> None:
    with zipfile.ZipFile(dest, "w", zipfile.ZIP_DEFLATED) as z:
        for f in sorted(src.rglob("*")):
            if f.is_file():
                z.write(f, Path(root_name) / f.relative_to(src))


def package_server(v: str) -> None:
    import tarfile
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


# --- release checks (plan CI-B) ------------------------------------------------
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
                 ".github/actions/build-gdextension", ".github/actions/setup-sccache")
RELEASE_LIBS = ("windows-x64", "android-arm64", "ios-arm64")


def gh_api(path: str) -> dict:
    p = subprocess.run(["gh", "api", "-X", "GET", path], capture_output=True, text=True)
    if p.returncode != 0:
        sys.exit(f"gh api {path} failed: {p.stderr.strip()}")
    return json.loads(p.stdout)


def gh_write(method: str, path: str, body: dict) -> dict:
    p = subprocess.run(["gh", "api", "-X", method, path, "--input", "-"], input=json.dumps(body),
                       capture_output=True, text=True)
    if p.returncode != 0:
        sys.exit(f"gh api {method} {path} failed: {p.stderr.strip()}")
    return json.loads(p.stdout or "{}")


MAIN_RED_LABEL = "main-red"


def cmd_main_alert(run_id: str, dry_run: bool) -> None:
    """A finished run on main (push or nightly) keeps one open issue per
    workflow up to date: opened, or commented on, when the run fails, and
    closed when the workflow is green again. The release gate only reads the
    newest run, so without this a failure between merges goes unseen."""
    repo = os.environ.get("GITHUB_REPOSITORY", "josephlee222/webspace")
    run_ = gh_api(f"repos/{repo}/actions/runs/{run_id}")
    name, result, sha = run_["name"], run_["conclusion"], run_["head_sha"][:7]
    title = f"main is red: {name}"
    issues = gh_api(f"repos/{repo}/issues?state=open&labels={MAIN_RED_LABEL}&per_page=100")
    issue = next((i for i in issues if i["title"] == title and "pull_request" not in i), None)

    def act(what: str, method: str, path: str, body: dict) -> None:
        print(what)
        if not dry_run:
            gh_write(method, path, body)

    if result == "success":
        if issue:
            act(f"closing #{issue['number']}: {name} is green at {sha}", "POST",
                f"repos/{repo}/issues/{issue['number']}/comments",
                {"body": f"Green again at {sha}: {run_['html_url']}"})
            act("", "PATCH", f"repos/{repo}/issues/{issue['number']}", {"state": "closed"})
        else:
            print(f"{name} is green at {sha}; no open issue")
        return
    if result not in ("failure", "timed_out", "startup_failure"):
        print(f"{name} ended {result}; nothing to report")
        return
    jobs = gh_api(f"repos/{repo}/actions/runs/{run_id}/jobs?per_page=100")["jobs"]
    bad = [j for j in jobs if j["conclusion"] in ("failure", "timed_out", "cancelled")]
    lines = [f"- [{j['name']}]({j['html_url']}): {j['conclusion']}" for j in bad] or ["- (no failed job listed)"]
    text = (f"[{name} run {run_['run_number']}]({run_['html_url']}) on {sha} "
            f"({run_['event']}) ended {result}.\n\n" + "\n".join(lines))
    if issue:
        act(f"commenting on #{issue['number']}", "POST", f"repos/{repo}/issues/{issue['number']}/comments",
            {"body": text})
        return
    if not dry_run:
        subprocess.run(["gh", "api", "-X", "POST", f"repos/{repo}/labels", "-f", f"name={MAIN_RED_LABEL}",
                        "-f", "color=d73a4a", "-f", "description=A workflow on main failed"],
                       capture_output=True)  # already there: 422, fine
    act(f"opening: {title}", "POST", f"repos/{repo}/issues",
        {"title": title, "labels": [MAIN_RED_LABEL],
         "body": text + "\n\nThis issue closes itself when the workflow is green on main again."})
    print(text)


CI_WORKFLOWS = ("client", "server", "samples", "ci")
# Weekly alert (alerts.yml): a client pull request's checks should finish in
# this many minutes (plan M12, Gate M12 asks for 4.5).
CI_PR_LIMIT_MIN = 5.0


def _iso(t: str) -> float:
    from datetime import datetime
    return datetime.fromisoformat(t.replace("Z", "+00:00")).timestamp()


def ci_run_minutes(repo: str, run: dict) -> float | None:
    """Wall time of a finished run: its first job start to its last job end
    (queueing before the first job is left out)."""
    jobs = gh_api(f"repos/{repo}/actions/runs/{run['id']}/jobs?per_page=100")["jobs"]
    done = [j for j in jobs if j.get("started_at") and j.get("completed_at") and j["conclusion"] != "skipped"]
    if not done:
        return None
    return (max(_iso(j["completed_at"]) for j in done) - min(_iso(j["started_at"]) for j in done)) / 60


def cmd_ci_times(runs: int, alert: bool) -> None:
    """Each workflow's median wall time over its last RUNS successful pull
    request and main runs, from the GitHub API (needs gh). With --alert, opens
    (or updates) an issue labelled ci-slow when client pull requests take
    longer than CI_PR_LIMIT_MIN, and closes it when they are back under."""
    import statistics
    repo = os.environ.get("GITHUB_REPOSITORY", "josephlee222/webspace")
    rows, client_pr = [], None
    for wf in CI_WORKFLOWS:
        for event, label in (("pull_request", "pull requests"), ("push", "main")):
            found = gh_api(f"repos/{repo}/actions/workflows/{wf}.yml/runs?event={event}&status=success"
                           f"&per_page={runs}")["workflow_runs"]
            times = [t for t in (ci_run_minutes(repo, r) for r in found) if t is not None]
            if not times:
                continue
            med = statistics.median(times)
            rows.append((wf, label, len(times), med, max(times)))
            if wf == "client" and event == "pull_request":
                client_pr = med
    print(f"{'workflow':<10} {'runs':<14} {'n':>3} {'median':>8} {'slowest':>8}")
    for wf, label, n, med, top in rows:
        print(f"{wf:<10} {label:<14} {n:>3} {med:>6.1f} m {top:>6.1f} m")
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as f:
            f.write("| Workflow | Runs | n | Median | Slowest |\n| --- | --- | --- | --- | --- |\n")
            for wf, label, n, med, top in rows:
                f.write(f"| {wf} | {label} | {n} | {med:.1f} min | {top:.1f} min |\n")
    if not alert or client_pr is None:
        return
    title = "CI is slow: client pull request checks"
    issues = gh_api(f"repos/{repo}/issues?state=open&labels=ci-slow&per_page=100")
    issue = next((i for i in issues if i["title"] == title and "pull_request" not in i), None)
    if client_pr <= CI_PR_LIMIT_MIN:
        print(f"client pull requests: median {client_pr:.1f} min, within {CI_PR_LIMIT_MIN} min")
        if issue:
            gh_write("POST", f"repos/{repo}/issues/{issue['number']}/comments",
                     {"body": f"Back to a median of {client_pr:.1f} min."})
            gh_write("PATCH", f"repos/{repo}/issues/{issue['number']}", {"state": "closed"})
        return
    text = (f"The median client pull request run over the last {runs} green runs took {client_pr:.1f} min "
            f"(limit {CI_PR_LIMIT_MIN} min). Find the slow job in `python tools/build.py ci-times` and the "
            "runs' job timings.")
    if issue:
        gh_write("POST", f"repos/{repo}/issues/{issue['number']}/comments", {"body": text})
    else:
        subprocess.run(["gh", "api", "-X", "POST", f"repos/{repo}/labels", "-f", "name=ci-slow",
                        "-f", "color=fbca04", "-f", "description=CI takes longer than its target"],
                       capture_output=True)  # already there: 422, fine
        gh_write("POST", f"repos/{repo}/issues", {"title": title, "labels": ["ci-slow"],
                                                  "body": text + "\n\nThis issue closes itself when CI is fast again."})
    print(text)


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


# --- crash reports (plan M6.9) -----------------------------------------------


def cmd_docs(commands: set[str]) -> None:
    """Docs checks (tools/docs_check.py): links, the index, the page template,
    build.py commands the docs name, and VERSIONS.md against the build files."""
    spec = importlib.util.spec_from_file_location("docs_check", ROOT / "tools" / "docs_check.py")
    docs_check = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(docs_check)
    tool_pins = {"PEBBLE": PEBBLE_VERSION, "govulncheck": GOVULNCHECK_VERSION, "GUT": GUT_VERSION,
                 "FlatBuffers": FLATC_VERSION, "gltfpack": GLTFPACK_VERSION}
    problems = docs_check.check(ROOT, commands, tool_pins)
    for p in problems:
        print(p)
    print(f"docs: {len(problems)} problems")
    if problems:
        sys.exit(1)


def cmd_admin_test(out: Path) -> None:
    """0.4.0 R.18: the admin page in Chromium (tools/admin_smoke.py), on an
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
    sys.path.insert(0, str(ROOT / "tools"))
    import admin_smoke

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
        port = _free_port()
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
            server = _start_wsd([wsd, "serve", "--config", config], base, log)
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
        with open(work / "wsd-busy.log", "wb") as log, open(work / "loadbot.log", "wb") as bot_log:
            server = _start_wsd([wsd, "serve", "--config", config], base, log)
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


def cmd_crash_test() -> None:
    """Gate for M6.9: a forced crash leaves a crash report on the next start.
    Runs the client headless with --crash-test (OS.crash), then once more;
    the second run prints the report path (CrashReporter)."""
    g = import_client()
    first = subprocess.run([g, "--headless", "--path", CLIENT, "--", "--crash-test"],
                           capture_output=True, text=True, timeout=120)
    print(first.stdout[-2000:], first.stderr[-2000:])
    if first.returncode == 0:
        sys.exit("crash-test: the forced crash did not crash")
    second = subprocess.run([g, "--headless", "--path", CLIENT, "--quit-after", "30"],
                            capture_output=True, text=True, timeout=120)
    out = second.stdout + second.stderr
    print(out[-2000:])
    if "webspace: crash report saved" not in out:
        sys.exit("crash-test: no crash report after the forced crash")
    print("crash-test: report written")


# --- main -------------------------------------------------------------------


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)

    a = sub.add_parser("assets", help="generate sample spaces and avatars")
    a.add_argument("--check", action="store_true", help="fail if a committed space.json is stale")
    a.add_argument("--city", action="store_true", help="also the Neon City sample (about 180 MB of districts, about 1.5 min)")
    a.add_argument("-j", "--jobs", type=int, default=0, help="spaces built at once (default: one per two cores, "
                   f"at most {ASSET_JOBS_MAX})")

    n = sub.add_parser("native", help="build the GDExtension")
    n.add_argument("-t", "--target", choices=TARGETS, default=host_target())
    n.add_argument("--release", action="store_true")

    t = sub.add_parser("test", help="run tests")
    t.add_argument("what", nargs="?", default="all", choices=["core", "gut", "go", "py", "logic", "samples", "all"])
    t.add_argument("--race", action="store_true", help="go test -race (needs cgo)")
    t.add_argument("-t", "--target", choices=["linux-x64", "windows-x64", "macos"], default=host_target(),
                   help="native target for core tests")
    t.add_argument("--shards", type=int, default=1, metavar="N",
                   help="GUT: run N processes at once, scripts split by recorded time")
    t.add_argument("--shard", metavar="K/N", help="GUT: run only shard K of N")
    t.add_argument("--record-durations", action="store_true",
                   help="GUT: rewrite client/tests/durations.json from this run's times")
    t.add_argument("--city", action="store_true",
                   help="logic: only Neon City's scripts (generate the city first)")
    t.add_argument("gut_args", nargs="*", help="extra GUT arguments after --, e.g. -- -gselect=test_portals")

    f = sub.add_parser("fuzz", help="libFuzzer run of the parsers (clang)")
    f.add_argument("--seconds", type=int, default=60, help="per target")

    e = sub.add_parser("export", help="export the app")
    e.add_argument("target", choices=list(EXPORTS))
    e.add_argument("--release", action="store_true")
    e.add_argument("--skip-native", action="store_true", help="use the library already in client/bin")

    s = sub.add_parser("server", help="build wsd")
    s.add_argument("--all", action="store_true", help="all 6 OS/arch release binaries")

    p = sub.add_parser("proto", help="regenerate Go and C++ protocol code")
    p.add_argument("--check", action="store_true", help="fail if generated code is out of date")

    m = sub.add_parser("smoke", help="install and run an Android APK on a connected emulator or device")
    m.add_argument("--apk", type=Path, default=ROOT / "export" / "android-emulator" / "Webspace.apk")
    m.add_argument("--timeout", type=int, default=240, help="seconds to wait for the plaza")
    m.add_argument("--shot", type=Path, default=ROOT / "export" / "smoke" / "android.png")

    k = sub.add_parser("pack", help="pack spaces with gltfpack (meshopt geometry, KTX2 textures)")
    k.add_argument("spaces", nargs="*", type=Path, help="space folders (default: samples/* except the city)")
    k.add_argument("-o", "--out", type=Path, default=BUILD / "packed", help="output root (default: build/packed)")

    sub.add_parser("theme", help="regenerate client/ui/theme.tres from the design tokens")

    gl = sub.add_parser("gallery", help="render the UI kit gallery and check it (touch sizes, clipped text, names)")
    gl.add_argument("-o", "--out", type=Path, default=BUILD / "gallery", help="screenshot folder (default: build/gallery)")

    sh = sub.add_parser("shots", help="render sample spaces from their generators' cameras (PR pictures)")
    sh.add_argument("spaces", nargs="*", help="sample names or space folders (default: every sample but the city)")
    sh.add_argument("-o", "--out", type=Path, default=BUILD / "shots", help="pictures and stats (default: build/shots)")
    sh.add_argument("--size", default="1280x720", help="picture size, WIDTHxHEIGHT (default 1280x720)")
    sh.add_argument("--thumbnails", action="store_true",
                    help="also save each space's first view as its thumbnail.png and list it in space.json")
    sh.add_argument("--hours", default="", help="render skybox spaces at these hours, like 13,18.5,0")
    sh.add_argument("--people", action="append", default=[], metavar="SPACE:VIEW",
                    help="also render that view with the built-in avatars in front of the camera (repeatable)")

    pt = sub.add_parser("portraits", help="render the built-in avatars' portraits for Settings > You")
    pt.add_argument("--size", type=int, default=256, help="square size in pixels (default 256)")

    sc = sub.add_parser("screens", help="render every screen state and compare it with its baseline picture")
    sc.add_argument("-o", "--out", type=Path, default=BUILD / "screens", help="pictures and report.html (default: build/screens)")
    sc.add_argument("--update", action="store_true", help="write the new pictures as baselines instead of failing")
    sc.add_argument("--only", metavar="TEXT", help="only pictures whose name contains TEXT")
    sc.add_argument("--shards", type=int, default=1, metavar="N", help="render in N processes at once")
    sc.add_argument("--motion", action="store_true", help="render the motion strips (one row of frames per transition)")

    sub.add_parser("lint", help="gdlint and the UI structure rules (UiLint, ArchLint, StringLint)")
    st = sub.add_parser("strings", help="check the translation template client/i18n/messages.pot")
    st.add_argument("--update", action="store_true", help="rewrite the template from the UI scripts")
    sp = sub.add_parser("space", help="build voxel space sources (voxspace.json + .vox) into scene.glb + space.json")
    sp.add_argument("folders", nargs="+", type=Path)
    sp.add_argument("--check", action="store_true", help="fail if a committed space.json is stale")
    sub.add_parser("rounding", help="wsd's voxel builder has no fused multiply-adds, so every CPU builds the same bytes")
    nsp = sub.add_parser("new-space", help="start a voxel space from the starter template (docs/voxel-spaces.md)")
    nsp.add_argument("folder", type=Path)
    nsp.add_argument("--title", default="My space")
    nsp.add_argument("--size", type=float, default=32.0, help="lawn width in metres, 16 to 128 (default 32)")
    nsp.add_argument("--voxel", type=float, default=0.25, help="cube size in metres (default 0.25)")
    nsp.add_argument("--force", action="store_true", help="overwrite an existing voxspace.json")
    ns = sub.add_parser("new-screen", help="scaffold a screen: view, model, route and test (docs/ui.md)")
    ns.add_argument("name", help="lower_snake_case, like bookmarks")
    ns.add_argument("--layer", default="PAGE", choices=["SHEET", "PAGE", "DIALOG", "MENU"],
                    help="UiStack layer (default PAGE)")

    r = sub.add_parser("package", help="release files into dist/ (export TARGET --release first)")
    r.add_argument("what", nargs="+", choices=["windows", "android", "ios", "server"])

    rg = sub.add_parser("release-gate", help="CI: fail when main's latest checks are not green")
    rg.add_argument("--wait", type=int, default=60, metavar="MIN", help="wait this long for running checks")
    sub.add_parser("release-libs", help="CI: find release libraries main already built from the same sources")

    c = sub.add_parser("checksums", help="write SHA256SUMS for a folder of release files")
    c.add_argument("folder", type=Path, nargs="?", default=DIST)

    sub.add_parser("docs", help="check the docs: links, index, page template, commands named, VERSIONS.md")
    sub.add_parser("crash-test", help="force a crash and check that a crash report follows")
    at = sub.add_parser("admin-test", help="Chromium smoke test of the wsd admin page, empty and busy, desktop and phone")
    at.add_argument("--out", type=Path, default=BUILD / "admin-test", help="where the screenshots go")
    ma = sub.add_parser("main-alert", help="CI: open, update or close the issue for a red workflow on main")
    ma.add_argument("--run-id", required=True, help="the finished workflow run")
    ma.add_argument("--dry-run", action="store_true", help="print what would change")
    ct = sub.add_parser("ci-times", help="median wall time of each workflow's recent green runs (GitHub API)")
    ct.add_argument("--runs", type=int, default=10, metavar="N", help="runs per workflow and event (default 10)")
    ct.add_argument("--alert", action="store_true", help="CI: open or close the ci-slow issue")
    lt = sub.add_parser("load", help="load tests: bots against a local wsd, with limits (no name lists them)")
    lt.add_argument("names", nargs="*", metavar="NAME")
    lt.add_argument("--seconds", type=int, help="measure for this long instead of the scenario's time (a quick look)")
    sub.add_parser("vulncheck", help="govulncheck over the wsd and loadbot binaries (known vulnerabilities)")
    cp = sub.add_parser("compat", help="the last v0.1 app vs the new wsd and spaces, the new app vs the old wsd")
    cp.add_argument("--old", default=COMPAT_OLD, metavar="X.Y.Z", help=f"the old release (default {COMPAT_OLD})")
    cp.add_argument("--only", choices=["old-app", "old-server"], help="run one direction")

    v = sub.add_parser("version", help="print the app version (VERSION, or WEBSPACE_VERSION from a tag)")
    v.add_argument("--check", action="store_true", help="fail if WEBSPACE_VERSION differs from VERSION")
    vs = v.add_mutually_exclusive_group()
    vs.add_argument("--set", metavar="X.Y.Z", help="write this version to VERSION, project.godot and the presets")
    vs.add_argument("--bump", choices=["patch", "minor", "major"], help="raise VERSION by one step (like --set)")

    args = ap.parse_args()
    match args.cmd:
        case "assets":
            cmd_assets(args.check, args.city, args.jobs)
        case "native":
            cmd_native(args.target, args.release)
        case "test":
            cmd_test(args.what, args.race, args.target, args.gut_args, args.shards,
                     parse_shard(args.shard), args.record_durations, args.city)
        case "fuzz":
            cmd_fuzz(args.seconds)
        case "export":
            cmd_export(args.target, args.release, args.skip_native)
        case "server":
            cmd_server(args.all)
        case "proto":
            cmd_proto(args.check)
        case "pack":
            cmd_pack(args.spaces, args.out)
        case "smoke":
            cmd_smoke(args.apk, args.timeout, args.shot)
        case "theme":
            cmd_theme()
        case "gallery":
            cmd_gallery(args.out)
        case "shots":
            cmd_shots(args.spaces, args.out, args.size, args.thumbnails, args.hours, args.people)
        case "portraits":
            cmd_portraits(args.size)
        case "screens":
            cmd_screens(args.out, args.update, args.only, args.shards, args.motion)
        case "lint":
            cmd_lint()
        case "strings":
            cmd_strings(args.update)
        case "rounding":
            cmd_rounding()
        case "space":
            cmd_space(args.folders, args.check)
        case "new-space":
            cmd_new_space(args.folder, args.title, args.size, args.voxel, args.force)
        case "new-screen":
            cmd_new_screen(args.name, args.layer)
        case "package":
            cmd_package(args.what)
        case "release-gate":
            cmd_release_gate(args.wait)
        case "release-libs":
            cmd_release_libs()
        case "checksums":
            cmd_checksums(args.folder)
        case "docs":
            cmd_docs(set(sub.choices))
        case "crash-test":
            cmd_crash_test()
        case "admin-test":
            cmd_admin_test(args.out)
        case "load":
            cmd_load(args.names, args.seconds)
        case "vulncheck":
            cmd_vulncheck()
        case "ci-times":
            cmd_ci_times(args.runs, args.alert)
        case "main-alert":
            cmd_main_alert(args.run_id, args.dry_run)
        case "compat":
            cmd_compat(args.old, args.only)
        case "version":
            cmd_version(args.check, args.set, args.bump)


if __name__ == "__main__":
    main()
