"""Generated code: the realtime protocol (flatc) and the contract file."""

from __future__ import annotations

import argparse
import io
import os
import platform
import stat
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

from . import contractgen
from .core import EXE, ROOT, fetch, run, tool_cache

FLATC_VERSION = "26.12.11"  # keep in sync with VERSIONS.md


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
        pairs += [(Path(tmp) / p, ROOT / p) for p in contractgen.files(ROOT)]
        have = {p for p in (ROOT / wsproto).rglob("*.go")}
        stale = [str(b.relative_to(ROOT)) for a, b in pairs if not b.exists() or a.read_bytes() != b.read_bytes()]
        stale += [str(p.relative_to(ROOT)) for p in have - {b for _, b in pairs}]
        if stale:
            sys.exit("generated protocol code is out of date (run: python tools/build.py proto):\n  " + "\n  ".join(stale))
    print("generated protocol code is up to date")


def add_commands(sub: argparse._SubParsersAction) -> None:
    p = sub.add_parser("proto", help="regenerate Go and C++ protocol code")
    p.add_argument("--check", action="store_true", help="fail if generated code is out of date")
    p.set_defaults(run=lambda a: cmd_proto(a.check))
