"""The Godot project: import, bundled space, theme, lint, strings, new screens."""

from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from .core import CLIENT, COMPAT_DIR, godot, need, run
from .spaces import copy_piece_library

GUT_VERSION = "v9.7.1"  # keep in sync with VERSIONS.md


def import_client() -> str:
    """Imports the client project, with the files it gets from elsewhere in
    the repository, and returns the Godot to run it with."""
    copy_piece_library()
    g = godot()
    subprocess.run([g, "--headless", "--path", CLIENT, "--import"], capture_output=True)
    return g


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


def cmd_theme() -> None:
    """Saves ThemeBuilder's dark output as the project theme (test_ui_tokens checks it)."""
    g = import_client()
    run(g, "--headless", "--path", CLIENT, "-s", "res://ui/save_theme.gd")
    print("wrote client/ui/theme.tres")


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


def add_commands(sub: argparse._SubParsersAction) -> None:
    p = sub.add_parser("theme", help="regenerate client/ui/theme.tres from the design tokens")
    p.set_defaults(run=lambda a: cmd_theme())

    p = sub.add_parser("lint", help="gdlint and the UI structure rules (UiLint, ArchLint, StringLint)")
    p.set_defaults(run=lambda a: cmd_lint())

    p = sub.add_parser("strings", help="check the translation template client/i18n/messages.pot")
    p.add_argument("--update", action="store_true", help="rewrite the template from the UI scripts")
    p.set_defaults(run=lambda a: cmd_strings(a.update))

    p = sub.add_parser("new-screen", help="scaffold a screen: view, model, route and test (docs/ui.md)")
    p.add_argument("name", help="lower_snake_case, like bookmarks")
    p.add_argument("--layer", default="PAGE", choices=["SHEET", "PAGE", "DIALOG", "MENU"],
                    help="UiStack layer (default PAGE)")
    p.set_defaults(run=lambda a: cmd_new_screen(a.name, a.layer))

    p = sub.add_parser("crash-test", help="force a crash and check that a crash report follows")
    p.set_defaults(run=lambda a: cmd_crash_test())
