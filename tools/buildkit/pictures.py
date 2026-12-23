"""Rendered pictures: kit gallery, spaces, portraits, screen baselines."""

from __future__ import annotations

import argparse
import json
import os
import platform
import shutil
import subprocess
import sys
from pathlib import Path

from .core import BUILD, CLIENT, ROOT, run, xvfb
from .server import wsd_bin
from .spaces import HEAVY_SAMPLES, cmd_assets, ensure_gltfgen_deps, space_folder
from .app import import_client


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
    run(*xvfb(cmd, "gallery"))
    print(f"gallery screenshots in {out}")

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


# --renderer names: what draws the app where. "phone" is right on a real phone
# only: Mesa's software Vulkan driver loses the sun there (its 16-bit shader
# arithmetic; every light with shadows goes dark), so pictures made without a
# GPU use "app", which looks the same as a phone does.
RENDERERS = {"app": ("vulkan", "forward_plus"), "phone": ("vulkan", "mobile"), "browser": ("opengl3", "gl_compatibility")}


def shots_command(godot: str, renderer: str, views: Path, folder: Path, out: Path, width: int, height: int) -> list[str]:
    """The Godot command that renders `views` of the space in `folder` (tools/shots)."""
    driver, method = RENDERERS[renderer]
    return [godot, "--path", str(CLIENT), "--rendering-driver", driver, "--rendering-method", method,
            "-s", str(ROOT / "tools" / "shots" / "shots.gd"), "--",
            str(views), str(folder), str(out.resolve()), str(width), str(height)]


def cmd_shots(spaces: list[str], out: Path, size: str, thumbnails: bool = False, hours: str = "",
              people: list[str] | None = None, renderer: str = "app") -> None:
    """Pictures of sample spaces from the cameras their generators list
    (SpaceScene.view), rendered by the app's own loader and lighting
    (--renderer app, phone or browser), plus stats.json with triangles and
    draw calls per view. Needs the host library (build.py native) and, on Linux
    without a display, xvfb-run and a Vulkan driver (mesa-vulkan-drivers).
    --thumbnails also saves each space's first view as <space>/thumbnail.png
    (320 x 180, plain git), which its space.json then lists.
    --hours 13,18.5,0 renders a space with a skybox at those hours of the day
    (views named <view>-h18_5), as a timed sky shows them.
    --people plaza:lobby renders that view again with the built-in avatars
    in front of the camera, near (<view>-people) and with their far copies
    (<view>-people-far)."""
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
    for name in names:
        folder = space_folder(name)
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
        cmd = shots_command(g, renderer, views, folder, out, width, height)
        if thumbnails:
            cmd.append(str((folder / "thumbnail.png").resolve()))
        if hours:
            cmd.append(f"hours={hours}")
        if name in people_views:
            cmd.append("people=" + ",".join(people_views[name]))
        run(*xvfb(cmd, "shots"))
        if thumbnails:  # space.json lists the new thumbnail
            if (folder / "generate.py").exists():
                run(sys.executable, folder / "generate.py")
            else:
                run(wsd_bin(), "build", folder)
    print(f"shots: pictures in {out}")

TEMPLATE_PICTURES = CLIENT / "creator" / "thumbs"
TEMPLATE_PICTURE_SIZE = (800, 450)


def cmd_template_pictures(names: list[str]) -> None:
    """Draws the finished templates' pictures for New space from their "card"
    view, into client/creator/thumbs/<name>.webp (plain git). Run it again
    when a template changes. Needs what shots needs."""
    ensure_gltfgen_deps()
    run(sys.executable, ROOT / "tools" / "gltfgen" / "templates.py")
    index = json.loads((CLIENT / "creator" / "templates" / "templates.json").read_text(encoding="utf-8"))
    finished = [t["name"] for t in index["templates"] if t["kind"] != "blank"]
    unknown = sorted(set(names) - set(finished))
    if unknown:
        sys.exit(f"template-pictures: not finished templates: {', '.join(unknown)} (one of {', '.join(finished)})")
    g = import_client()
    work = BUILD / "templates"
    width, height = TEMPLATE_PICTURE_SIZE
    for name in names or finished:
        folder = work / name
        shutil.rmtree(folder, ignore_errors=True)
        shutil.copytree(CLIENT / "creator" / "templates" / name, folder)
        source = folder / "voxspace.json"
        doc = json.loads(source.read_text(encoding="utf-8"))
        doc["views"] = [v for v in doc["views"] if v["name"] == "card"]
        source.write_text(json.dumps(doc), encoding="utf-8")
        run(wsd_bin(), "build", folder)
        cmd = shots_command(g, "app", folder / "views.json", folder, work / "shots", width * 2, height * 2)
        run(*xvfb([*cmd, str(TEMPLATE_PICTURES / f"{name}.webp"), f"thumb_size={width}x{height}"], "shots"))
    import_client()  # the new pictures' .import files

PORTRAITS = CLIENT / "avatar" / "portraits"


def cmd_portraits(size: int) -> None:
    """Renders the built-in avatars' portraits (head and shoulders, clear
    background) into client/avatar/portraits/<name>.png for Settings > You.
    Plain git, like the icons; run it again when an avatar
    changes. Needs xvfb-run and a Vulkan driver on Linux without a display."""
    run(sys.executable, CLIENT / "avatar" / "models" / "generate.py")
    g = import_client()
    PORTRAITS.mkdir(parents=True, exist_ok=True)
    cmd = [g, "--path", str(CLIENT), "--rendering-driver", "vulkan", "--rendering-method", "mobile",
           "-s", str(ROOT / "tools" / "shots" / "portraits.gd"), "--", str(PORTRAITS), str(size)]
    run(*xvfb(cmd, "portraits"))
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
        cmd = xvfb(base, "screens")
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
            cmd = xvfb([*base, f"--shard={k}/{shards}"], "screens")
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
    audits = [f"  {r['name']}: {problem}" for r in results for problem in r["audit"]]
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
    else:
        print(f"screens: {len(results)} pictures, {len(bad)} not matching; report: {out / 'report.html'}")
    if audits:
        print("\n".join(audits))
        sys.exit(f"screens: {len(audits)} problems found by UiAudit; fix the screens, a new baseline doesn't help")
    if update:
        return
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


def add_commands(sub: argparse._SubParsersAction) -> None:
    p = sub.add_parser("gallery", help="render the UI kit gallery and check it (touch sizes, clipped text, names)")
    p.add_argument("-o", "--out", type=Path, default=BUILD / "gallery", help="screenshot folder (default: build/gallery)")
    p.set_defaults(run=lambda a: cmd_gallery(a.out))

    p = sub.add_parser("shots", help="render sample spaces from their generators' cameras (PR pictures)")
    p.add_argument("spaces", nargs="*", help="sample names or space folders (default: every sample but the city)")
    p.add_argument("-o", "--out", type=Path, default=BUILD / "shots", help="pictures and stats (default: build/shots)")
    p.add_argument("--size", default="1280x720", help="picture size, WIDTHxHEIGHT (default 1280x720)")
    p.add_argument("--thumbnails", action="store_true",
                    help="also save each space's first view as its thumbnail.png and list it in space.json")
    p.add_argument("--hours", default="", help="render skybox spaces at these hours, like 13,18.5,0")
    p.add_argument("--people", action="append", default=[], metavar="SPACE:VIEW",
                    help="also render that view with the built-in avatars in front of the camera (repeatable)")
    p.add_argument("--renderer", choices=list(RENDERERS), default="app",
                    help="draw as the app on a computer does (default), as a phone (needs a GPU) or as a browser")
    p.set_defaults(run=lambda a: cmd_shots(a.spaces, a.out, a.size, a.thumbnails, a.hours, a.people, a.renderer))

    p = sub.add_parser("template-pictures", help="render the ready-made templates' pictures for New space")
    p.add_argument("names", nargs="*", help="templates (default: every finished one)")
    p.set_defaults(run=lambda a: cmd_template_pictures(a.names))

    p = sub.add_parser("portraits", help="render the built-in avatars' portraits for Settings > You")
    p.add_argument("--size", type=int, default=256, help="square size in pixels (default 256)")
    p.set_defaults(run=lambda a: cmd_portraits(a.size))

    p = sub.add_parser("screens", help="render every screen state and compare it with its baseline picture")
    p.add_argument("-o", "--out", type=Path, default=BUILD / "screens", help="pictures and report.html (default: build/screens)")
    p.add_argument("--update", action="store_true", help="write the new pictures as baselines instead of failing")
    p.add_argument("--only", metavar="TEXT", help="only pictures whose name contains TEXT")
    p.add_argument("--shards", type=int, default=1, metavar="N", help="render in N processes at once")
    p.add_argument("--motion", action="store_true", help="render the motion strips (one row of frames per transition)")
    p.set_defaults(run=lambda a: cmd_screens(a.out, a.update, a.only, a.shards, a.motion))
