"""Spaces: generate, build and pack them."""

from __future__ import annotations

import argparse
import hashlib
import importlib.util
import io
import os
import platform
import re
import shutil
import stat
import subprocess
import sys
import zipfile
from pathlib import Path

from .core import ASSET_JOBS_MAX, BUILD, CLIENT, EXE, ROOT, fetch, need, run, run_parallel, tool_cache
from .server import wsd_bin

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
# Samples too heavy for every run (hundreds of MB): built only when asked.
HEAVY_SAMPLES = {"city"}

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
               [py, ROOT / "tools" / "gltfgen" / "avatar_fixtures.py"],  # test avatars
               [py, ROOT / "tools" / "gltfgen" / "neon_fixtures.py"],  # neon test corner
               [py, ROOT / "tools" / "gltfgen" / "canvas_fixtures.py", "--space"],  # 30 build canvases
               [py, ROOT / "tools" / "gltfgen" / "district_fixtures.py"],  # 3 x 3 streamed test city
               [py, ROOT / "tools" / "gltfgen" / "traffic_fixtures.py"]]  # 400 cars on 12 lanes
    run_parallel(builds, jobs or min(ASSET_JOBS_MAX, max(1, (os.cpu_count() or 2) // 2)), env={"WSD_BIN": str(wsd)})
    bundle_sample(packed=False)
    copy_piece_library()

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


# The piece library (docs/pieces.md) and the app's copy of what it reads of it,
# made on every import of the client and not committed.
PIECE_LIBRARY = ROOT / "server" / "internal" / "pieces" / "library"
APP_PIECES = CLIENT / "creator" / "pieces"


def copy_piece_library() -> None:
    """The templates, When/Then steps, block font and built-in pictures the
    editor reads (res://creator/pieces). Only changed files are written, so
    Godot does not import the rest again."""
    for kind in ("*.json", "pictures/*.png"):
        want = {p.relative_to(PIECE_LIBRARY): p.read_bytes() for p in PIECE_LIBRARY.glob(kind)}
        for old in APP_PIECES.glob(kind):
            if old.relative_to(APP_PIECES) not in want:
                old.unlink()
        for name, data in want.items():
            path = APP_PIECES / name
            if not path.exists() or path.read_bytes() != data:
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(data)


def cmd_new_space(folder: Path, title: str, size: float, voxel: float, force: bool) -> None:
    """Writes the starter voxel space into FOLDER and builds it."""
    ensure_gltfgen_deps()
    run(sys.executable, VOXSPACE, folder, "--title", title, "--size", str(size), "--voxel", str(voxel),
        *(["--force"] if force else []))
    cmd_space([folder], check=False)
    print(f"next: edit {folder / 'voxels'}/*.vox in Goxel or MagicaVoxel (or {folder / 'voxspace.json'}), then\n"
          f"  python tools/build.py space {folder}\n  python tools/build.py shots {folder}")


def space_folder(name: str) -> Path:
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


def add_commands(sub: argparse._SubParsersAction) -> None:
    p = sub.add_parser("assets", help="generate sample spaces and avatars")
    p.add_argument("--check", action="store_true", help="fail if a committed space.json is stale")
    p.add_argument("--city", action="store_true", help="also the Neon City sample (about 180 MB of districts, about 1.5 min)")
    p.add_argument("-j", "--jobs", type=int, default=0, help="spaces built at once (default: one per two cores, "
                   f"at most {ASSET_JOBS_MAX})")
    p.set_defaults(run=lambda a: cmd_assets(a.check, a.city, a.jobs))

    p = sub.add_parser("pack", help="pack spaces with gltfpack (meshopt geometry, KTX2 textures)")
    p.add_argument("spaces", nargs="*", type=Path, help="space folders (default: samples/* except the city)")
    p.add_argument("-o", "--out", type=Path, default=BUILD / "packed", help="output root (default: build/packed)")
    p.set_defaults(run=lambda a: cmd_pack(a.spaces, a.out))

    p = sub.add_parser("space", help="build voxel space sources (voxspace.json + .vox) into scene.glb + space.json")
    p.add_argument("folders", nargs="+", type=Path)
    p.add_argument("--check", action="store_true", help="fail if a committed space.json is stale")
    p.set_defaults(run=lambda a: cmd_space(a.folders, a.check))

    p = sub.add_parser("rounding", help="wsd's voxel builder has no fused multiply-adds, so every CPU builds the same bytes")
    p.set_defaults(run=lambda a: cmd_rounding())

    p = sub.add_parser("new-space", help="start a voxel space from the starter template (docs/voxel-spaces.md)")
    p.add_argument("folder", type=Path)
    p.add_argument("--title", default="My space")
    p.add_argument("--size", type=float, default=32.0, help="lawn width in metres, 16 to 128 (default 32)")
    p.add_argument("--voxel", type=float, default=0.25, help="cube size in metres (default 0.25)")
    p.add_argument("--force", action="store_true", help="overwrite an existing voxspace.json")
    p.set_defaults(run=lambda a: cmd_new_space(a.folder, a.title, a.size, a.voxel, a.force))
