"""Does a space look the same in a browser as in the app?"""

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
from pathlib import Path

from .app import import_client
from .core import BUILD, CLIENT, ROOT, run, xvfb
from .pictures import shots_command
from .spaces import cmd_assets

# Space folder -> (views to compare, hours of the day for a timed sky). Between
# them: sun and shade, dusk and moonlight, grass, neon with its baked light,
# holograms, and cars.
LOOKS: dict[str, tuple[list[str], str]] = {
    "samples/plaza": (["lobby"], "13,18.5,0"),
    "samples/farm": (["gate"], ""),
    "client/tests/fixtures/neon/corner": (["street"], ""),
    "client/tests/fixtures/traffic/town12": (["over"], ""),
}
SIZE = (640, 360)


def cmd_looks(out: Path, only_spaces: list[str]) -> None:
    """Renders a few views as the app draws them and as a browser does, and
    fails where the two differ in colour or brightness (tools/shots/
    compare_looks.gd says how it compares). OUT gets the pictures side by side.
    Needs what `shots` needs."""
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    cmd_assets()
    g = import_client()
    for folder, (names, hours) in LOOKS.items():
        if only_spaces and Path(folder).name not in only_spaces:
            continue
        views = json.loads((ROOT / folder / "views.json").read_text(encoding="utf-8"))
        views["views"] = [v for v in views["views"] if v["name"] in names]
        if len(views["views"]) != len(names):
            sys.exit(f"looks: {folder} lacks one of the views {names}")
        space = Path(folder).name
        only = out / f"{space}-views.json"
        only.write_text(json.dumps(views), encoding="utf-8")
        print(f"+ {space}, as the app and as a browser", flush=True)
        jobs = []
        # At once: each is mostly one thread. Both with the browser's floor under
        # how dark a night gets (NightFloor): this is about colours.
        for renderer in ("app", "browser"):
            cmd = shots_command(g, renderer, only, ROOT / folder, out / renderer, *SIZE)
            log = out / f"{space}-{renderer}.log"
            with open(log, "w", encoding="utf-8") as f:
                jobs.append((subprocess.Popen(xvfb([*cmd, "night=gl_compatibility", *([f"hours={hours}"] if hours else [])], "looks"),
                                              cwd=ROOT, stdout=f, stderr=subprocess.STDOUT), log))
        for proc, log in jobs:
            if proc.wait(timeout=600) != 0:
                print(log.read_text(encoding="utf-8", errors="replace"))
                sys.exit(f"looks: no pictures ({log.name})")
    run(g, "--headless", "--path", CLIENT, "-s", ROOT / "tools" / "shots" / "compare_looks.gd", "--",
        (out / "app").resolve(), (out / "browser").resolve(), out.resolve())


def add_commands(sub: argparse._SubParsersAction) -> None:
    p = sub.add_parser("looks", help="compare how spaces look in a browser with how the app shows them")
    p.add_argument("-o", "--out", type=Path, default=BUILD / "looks", help="pictures side by side (default: build/looks)")
    p.add_argument("spaces", nargs="*", help=f"only these: {', '.join(Path(f).name for f in LOOKS)} (default: all)")
    p.set_defaults(run=lambda a: cmd_looks(a.out, a.spaces))
