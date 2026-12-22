"""The C++ core and the GDExtension: build, test, fuzz."""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from .core import BUILD, CLIENT, NATIVE, TARGETS, build_dir, host_target, need, run
from .emscripten import emscripten_env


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
    env = emscripten_env() if target == "web" else None
    run(*configure, cwd=NATIVE, env=env)
    run("cmake", "--build", out, "--parallel", cwd=NATIVE, env=env)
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


def test_core(target: str) -> None:
    """Catch2: client/native/core and the protocol round-trips."""
    out = cmd_native(target, release=False)
    run("ctest", "--test-dir", out, "--output-on-failure")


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


def add_commands(sub: argparse._SubParsersAction) -> None:
    p = sub.add_parser("native", help="build the GDExtension")
    p.add_argument("-t", "--target", choices=TARGETS, default=host_target())
    p.add_argument("--release", action="store_true")
    p.set_defaults(run=lambda a: cmd_native(a.target, a.release))

    p = sub.add_parser("fuzz", help="libFuzzer run of the parsers (clang)")
    p.add_argument("--seconds", type=int, default=60, help="per target")
    p.set_defaults(run=lambda a: cmd_fuzz(a.seconds))
