"""Test suites: Go, GUT, Python, logic scripts, samples, docs."""

from __future__ import annotations

import argparse
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

from . import docs_check
from .core import BUILD, CLIENT, ROOT, SERVER, host_target, need, run
from .server import GOVULNCHECK_VERSION, PEBBLE_VERSION, pebble, wsd_bin
from .proto import FLATC_VERSION
from .spaces import GLTFPACK_VERSION, HEAVY_SAMPLES, cmd_assets, cmd_pack, ensure_gltfgen_deps
from .native import test_core
from .app import GUT_VERSION, import_client, setup_gut


def test_go(race: bool) -> None:
    need("go")
    unformatted = subprocess.run(["gofmt", "-l", "."], cwd=SERVER, capture_output=True, text=True).stdout
    # Generated FlatBuffers code is gofmt'ed by `proto`, so nothing is exempt.
    if unformatted.strip():
        sys.exit("gofmt needed:\n" + unformatted)
    run("go", "vet", "./...", cwd=SERVER)
    peb = pebble()
    run("go", "test", *(["-race"] if race else []), "./...", cwd=SERVER, env={"PEBBLE": peb} if peb else None)

GUT_OUT = BUILD / "gut"
# Seconds per test script from the last full run (build.py test gut
# --record-durations), used to split scripts evenly over parallel shards.
GUT_DURATIONS = CLIENT / "tests" / "durations.json"
GUT_PORT_STRIDE = 1000  # each shard's port range (tests/helpers/free_ports.gd)
GUT_SHARD_LIMIT = 12 * 60  # seconds; shards take 2 to 3 minutes, so one this slow hangs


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


def wait_shard(proc: subprocess.Popen, deadline: float) -> int | None:
    """The process's exit code, or None when it was still running at
    `deadline` (time.monotonic()) and had to be stopped."""
    try:
        return proc.wait(max(0.0, deadline - time.monotonic()))
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.wait()
        return None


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
    deadline = time.monotonic() + GUT_SHARD_LIMIT
    for k, proc, log in procs:
        code = wait_shard(proc, deadline)
        log.close()
        how = f"exit {code}" if code is not None else (
            f"stopped after {GUT_SHARD_LIMIT // 60} minutes: the last test in this log hangs")
        print(f"\n===== GUT shard {k}/{count} ({how}) =====", flush=True)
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


def cmd_docs(commands: set[str]) -> None:
    """Docs checks (docs_check.py): links, the index, the page template,
    build.py commands the docs name, and VERSIONS.md against the build files."""
    tool_pins = {"PEBBLE": PEBBLE_VERSION, "govulncheck": GOVULNCHECK_VERSION, "GUT": GUT_VERSION,
                 "FlatBuffers": FLATC_VERSION, "gltfpack": GLTFPACK_VERSION}
    problems = docs_check.check(ROOT, commands, tool_pins)
    for p in problems:
        print(p)
    print(f"docs: {len(problems)} problems")
    if problems:
        sys.exit(1)


def add_commands(sub: argparse._SubParsersAction) -> None:
    p = sub.add_parser("test", help="run tests")
    p.add_argument("what", nargs="?", default="all", choices=["core", "gut", "go", "py", "logic", "samples", "all"])
    p.add_argument("--race", action="store_true", help="go test -race (needs cgo)")
    p.add_argument("-t", "--target", choices=["linux-x64", "windows-x64", "macos"], default=host_target(),
                   help="native target for core tests")
    p.add_argument("--shards", type=int, default=1, metavar="N",
                   help="GUT: run N processes at once, scripts split by recorded time")
    p.add_argument("--shard", metavar="K/N", help="GUT: run only shard K of N")
    p.add_argument("--record-durations", action="store_true",
                   help="GUT: rewrite client/tests/durations.json from this run's times")
    p.add_argument("--city", action="store_true",
                   help="logic: only Neon City's scripts (generate the city first)")
    p.add_argument("gut_args", nargs="*", help="extra GUT arguments after --, e.g. -- -gselect=test_portals")
    p.set_defaults(run=lambda a: cmd_test(a.what, a.race, a.target, a.gut_args, a.shards, parse_shard(a.shard), a.record_durations, a.city))

    p = sub.add_parser("docs", help="check the docs: links, index, page template, commands named, VERSIONS.md")
    p.set_defaults(run=lambda a: cmd_docs(set(sub.choices)))
