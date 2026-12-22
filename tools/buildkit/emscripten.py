"""The pinned Emscripten SDK, which compiles the native library for browsers."""

from __future__ import annotations

import hashlib
import io
import os
import platform
import shutil
import sys
import tarfile
import zipfile
from pathlib import Path

from .core import fetch, need, tool_cache

# Godot loads the library as a side module of its own build, so this is the
# version Godot's web export templates are made with (VERSIONS.md).
EMSCRIPTEN_VERSION = "6.0.12"
EMSCRIPTEN_URL = ("https://storage.googleapis.com/webassembly/emscripten-releases-builds/{}/"
                  "6e9f6885cb17a3d6c8fd488a5cff730f50aba61d/{}")
# Folder, archive and its sha256 per host.
EMSCRIPTEN_BUILDS = {
    ("Linux", "x86_64"): ("linux", "wasm-binaries.tar.xz",
                          "7b073a102b07eca5a0fe344037681e53162639f3540432456874c0446a5e8fa7"),
    ("Linux", "aarch64"): ("linux", "wasm-binaries-arm64.tar.xz",
                           "207b288eef73de3aeb3e5e492b76e3e395d049eee9f6c96bfc4396ba275a9bac"),
    ("Darwin", "arm64"): ("mac", "wasm-binaries-arm64.tar.xz",
                          "8e91c0eca2b8728aa2babb32b805318eaf5e8d6652c6535163d0ea467a6d907c"),
    ("Windows", "AMD64"): ("win", "wasm-binaries.zip",
                           "51ac2e51a2c6eeba09fa04418496750662b5c1f022665814b0ee8f557c8328c9"),
}


def emscripten_env() -> dict[str, str]:
    """The environment a web build runs in. EMSCRIPTEN_ROOT, when set, is the
    `emscripten` folder of an SDK that is already set up; otherwise the
    pinned one is downloaded once (300 MB) and only needs Node.js."""
    if os.environ.get("EMSCRIPTEN_ROOT"):
        return {}
    host = (platform.system(), platform.machine())
    if host not in EMSCRIPTEN_BUILDS:
        sys.exit(f"no Emscripten build for {' '.join(host)}: install {EMSCRIPTEN_VERSION} and set EMSCRIPTEN_ROOT")
    node = need("node")
    cache = tool_cache(f"emscripten-{EMSCRIPTEN_VERSION}")
    sdk = cache / "install"
    if not sdk.exists():
        _download(cache, *EMSCRIPTEN_BUILDS[host])
    config = cache / "config"
    config.write_text(f"LLVM_ROOT={str(sdk / 'bin')!r}\nBINARYEN_ROOT={str(sdk)!r}\nNODE_JS={node!r}\n")
    return {"EMSCRIPTEN_ROOT": (sdk / "emscripten").as_posix(), "EM_CONFIG": str(config),
            "EM_CACHE": str(cache / "cache")}


def _download(cache: Path, folder: str, archive: str, sha256: str) -> None:
    data = fetch(EMSCRIPTEN_URL.format(folder, archive))
    if hashlib.sha256(data).hexdigest() != sha256:
        sys.exit(f"{archive}: sha256 mismatch")
    part = cache / "part"  # renamed when complete, so a stopped download leaves nothing half done
    shutil.rmtree(part, ignore_errors=True)
    part.mkdir(parents=True)
    if archive.endswith(".zip"):
        zipfile.ZipFile(io.BytesIO(data)).extractall(part)
    else:
        with tarfile.open(fileobj=io.BytesIO(data)) as tar:
            tar.extractall(part, filter="tar")
    (part / "install").rename(cache / "install")
    shutil.rmtree(part)
