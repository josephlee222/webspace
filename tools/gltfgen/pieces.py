"""Pieces: the parts a creator places that are not plain cubes (0.4.0 M22-C,
docs/pieces.md).

A voxspace.json (version 9) may list pieces, each a kind from the piece
library with a name, a place and its settings:

    "pieces": [
      {"kind": "button", "name": "bell", "position": [4, 0, 2], "yaw": 90,
       "settings": {"prompt": "Ring", "press": [{"do": "sound", "sound": "chime"}]}}
    ]

A kind is a webspace-piece/1 template in piece_library/<kind>.json: what
the editor's inspector shows (params) and what the piece becomes (build):
entries for the source's own lists (props, zones, panes, spawns, ...), parts
of logic.json, rules and files. The build expands every piece into those
before it builds the space, so the source keeps only the piece and its
settings (CLAUDE.md rule 10) and neither the app nor wsd knows any game.

    expansion = expand(doc, folder)    # Expansion(doc, models, files)

`doc` is the source with the pieces' entries added (and no pieces or
editor keys), `models` the .vox files of the pieces' generated models
(read by the builder, never written), `files` what the build writes beside
space.json: pane documents, sounds, data files and logic/pieces.json, the
pieces' rules, which logic/rules.json includes.

wsd expands pieces the same way in Go (server/internal/pieces); the
goldens in piece_library/goldens keep the two byte for byte equal
(`python tools/build.py pieces` writes them and the server's copy of the
library).
"""

from __future__ import annotations

import copy
import json
import math
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path, PurePosixPath

import numpy as np

from gltfgen import r
from voxfont import GLYPHS, HEIGHT as FONT_HEIGHT, text_rows

FORMAT = "webspace-piece/1"
STEPS_FORMAT = "webspace-piece-steps/1"
RULES_FORMAT = "webspace-rules/1"
LIBRARY = Path(__file__).resolve().parent / "piece_library"
PIECES_RULES = "pieces.json"  # in logic/, listed by rules.json's include
RULES_FILE = "logic/rules.json"
MODELS_DIR = "pieces"  # generated models: pieces/<piece>/<model>.vox (never written)

MAX_PIECES = 256
MAX_NAME = 16  # a piece's name prefixes what it makes; logic names stop at 32
MAX_STEPS = 6
CATEGORIES = ("arrive", "signs", "light_sound", "people", "interactive", "games")
PARAM_TYPES = ("text", "name", "address", "number", "int", "bool", "colour", "choice", "point", "points", "spawn",
               "piece", "avatar", "sound", "steps", "lines", "questions")
PARAM_KEYS = ("name", "type", "title", "help", "default", "min", "max", "max_length", "choices", "kinds", "answers",
              "min_items", "max_items", "player", "charset", "optional")
TEMPLATE_KEYS = ("format", "kind", "title", "category", "summary", "min_app", "yaw_step", "answers", "params",
                 "values", "example", "build")
# What a template's build may hold: lists the source already has, logic.json
# parts, nav, the rules and files.
LIST_KEYS = ("spawns", "portals", "lights", "colliders", "props", "zones", "interactables", "panes", "npcs", "sets",
             "canvases")
BUILD_KEYS = (*LIST_KEYS, "logic", "nav", "rules", "files")
LOGIC_SECTIONS = ("things", "lights", "panes", "sounds", "portals", "palettes")
RULES_MAPS = ("vars", "player_vars", "private", "private_player_vars", "data", "procs", "machines")
RULES_LISTS = ("timers", "saved")
RULES_ORDER = ("vars", "player_vars", "private", "private_player_vars", "data", "timers", "saved", "procs",
               "machines", "rules")
MODEL_VOXELS = (0.0625, 0.125, 0.25, 0.5, 1.0)
MODEL_MAX_SIDE = 128
DEFAULT_TEXT = 40

_LOGIC_NAME = re.compile(r"^[A-Za-z_][A-Za-z0-9_]{0,31}$")
_COLOUR = re.compile(r"^#[0-9a-fA-F]{6}$")
_AVATAR = re.compile(r"^builtin:[a-z0-9_-]{1,32}$")
_VERSION = re.compile(r"^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$")
_FULL = re.compile(r"^\$\{([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)*)\}$")
_PART = re.compile(r"\$\{([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)*)\}")
_SOUND = re.compile(r"^[a-z0-9_]{1,32}$")


class PieceError(ValueError):
    """A piece, a setting or a template is wrong; the message names it."""


class _Missing:
    """What a $if without else gives: the item or key is left out."""


MISSING = _Missing()


@dataclass
class Library:
    templates: dict[str, dict]
    steps: dict[str, dict]
    sounds: tuple[str, ...]
    root: Path

    def file(self, rel: str) -> bytes:
        p = PurePosixPath(rel)
        if p.is_absolute() or ".." in p.parts or not rel:
            raise PieceError(f"library file {rel!r} is outside the library")
        path = self.root / rel
        if not path.is_file():
            raise PieceError(f"library file {rel!r} not found")
        return path.read_bytes()


@dataclass
class Expansion:
    doc: dict
    models: dict[str, bytes] = field(default_factory=dict)
    files: dict[str, bytes] = field(default_factory=dict)
    min_app: str = ""


# ---------------------------------------------------------------------------
# The library
# ---------------------------------------------------------------------------

_cache: dict[Path, Library] = {}


def load_library(root: Path = LIBRARY) -> Library:
    """Reads and checks every template, the When/Then steps and the sounds."""
    root = Path(root)
    if root in _cache:
        return _cache[root]
    steps_doc = json.loads((root / "steps.json").read_text(encoding="utf-8"))
    if steps_doc.get("format") != STEPS_FORMAT or not isinstance(steps_doc.get("steps"), dict):
        raise PieceError(f"steps.json: format must be {STEPS_FORMAT!r} with a steps object")
    sounds = tuple(sorted(p.stem for p in (root / "sounds").glob("*.wav")))
    templates = {}
    for path in sorted(root.glob("*.json")):
        if path.name == "steps.json":
            continue
        t = json.loads(path.read_text(encoding="utf-8"))
        templates[path.stem] = t
    lib = Library(templates, steps_doc["steps"], sounds, root)
    for name, t in templates.items():
        check_template(t, name, lib)
    for name, st in lib.steps.items():
        _check_step_def(name, st, lib)
    _cache[root] = lib
    return lib


def _version(v: str) -> tuple[int, ...]:
    return tuple(int(x) for x in v.split("."))


def check_template(t, kind: str, lib: Library) -> None:
    w = f"piece_library/{kind}.json"
    if not isinstance(t, dict) or t.get("format") != FORMAT:
        raise PieceError(f"{w}: format must be {FORMAT!r}")
    unknown = sorted(set(t) - set(TEMPLATE_KEYS))
    if unknown:
        raise PieceError(f"{w}: unknown key {unknown[0]!r}")
    if t.get("kind") != kind or not _LOGIC_NAME.fullmatch(kind):
        raise PieceError(f"{w}: kind must be the file's name")
    for k in ("title", "summary"):
        if not isinstance(t.get(k), str) or not t[k]:
            raise PieceError(f"{w}: {k} is required")
    if t.get("category") not in CATEGORIES:
        raise PieceError(f"{w}: category is one of {', '.join(CATEGORIES)}")
    if "min_app" in t and not (isinstance(t["min_app"], str) and _VERSION.fullmatch(t["min_app"])):
        raise PieceError(f"{w}: min_app is a version such as 0.3.0")
    if t.get("yaw_step", 90) not in (1, 90) and "yaw_step" in t:
        raise PieceError(f"{w}: yaw_step is 90 (quarter turns only) or 1")
    answers = t.get("answers", [])
    if not isinstance(answers, list) or not all(isinstance(a, str) and _LOGIC_NAME.fullmatch(a) for a in answers):
        raise PieceError(f"{w}: answers lists event names")
    params = t.get("params")
    if not isinstance(params, list):
        raise PieceError(f"{w}: params must be a list")
    seen = set()
    for j, p in enumerate(params):
        pw = f"{w} params[{j}]"
        if not isinstance(p, dict) or set(p) - set(PARAM_KEYS):
            raise PieceError(f"{pw}: an object of {', '.join(PARAM_KEYS)}")
        name = p.get("name")
        if not isinstance(name, str) or not re.fullmatch(r"[a-z][a-z0-9_]{0,23}", name) or name in seen or name in (
                "name", "kind", "x", "y", "z", "yaw", "position", "i", "n", "owner", "player"):
            raise PieceError(f"{pw}: name must be new, lower case letters, digits and _, not a built-in")
        seen.add(name)
        if p.get("type") not in PARAM_TYPES:
            raise PieceError(f"{pw}: type is one of {', '.join(PARAM_TYPES)}")
        if not isinstance(p.get("title"), str) or not p["title"]:
            raise PieceError(f"{pw}: title is required")
        if "default" not in p:
            raise PieceError(f"{pw}: default is required")
        if p["type"] == "choice" and (not isinstance(p.get("choices"), list) or not p["choices"]
                                      or not all(isinstance(c, str) for c in p["choices"])):
            raise PieceError(f"{pw}: a choice lists its choices")
        _value(p, p["default"], f"{pw}.default", lib, None, default=True)
    if not isinstance(t.get("build"), dict) or set(t["build"]) - set(BUILD_KEYS):
        raise PieceError(f"{w}: build holds only {', '.join(BUILD_KEYS)}")
    ex = t.get("example")
    if not isinstance(ex, dict):
        raise PieceError(f"{w}: example is a piece's position, yaw and settings")


def _check_step_def(name: str, st, lib: Library) -> None:
    w = f"steps.json {name}"
    if not _LOGIC_NAME.fullmatch(name) or not isinstance(st, dict) or set(st) - {"title", "player", "fields", "do",
                                                                                "build"}:
        raise PieceError(f"{w}: title, player, fields, do and build")
    if not isinstance(st.get("title"), str) or not isinstance(st.get("do"), list):
        raise PieceError(f"{w}: title and do are required")
    for j, f in enumerate(st.get("fields", [])):
        if not isinstance(f, dict) or f.get("type") not in PARAM_TYPES or f["type"] == "steps" or not isinstance(
                f.get("name"), str):
            raise PieceError(f"{w} fields[{j}]: a param without steps")


# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------


def _num(v) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


class _Ctx:
    """What settings are checked against: the other pieces and spawns."""

    def __init__(self, pieces: list[dict], spawns: set[str], lib: Library) -> None:
        self.kinds = {p.get("name"): p.get("kind") for p in pieces if isinstance(p, dict)}
        self.spawns = spawns
        self.lib = lib


def _value(p: dict, v, w: str, lib: Library, ctx: _Ctx | None, default: bool = False):
    """Checks one setting against its param; returns it."""
    t = p["type"]
    if t in ("text", "name", "address"):
        most = p.get("max_length", DEFAULT_TEXT if t == "text" else 256 if t == "address" else 24)
        if not isinstance(v, str) or len(v) > most:
            raise PieceError(f"{w} is text of at most {most} characters")
        if t == "name" and v and not _LOGIC_NAME.fullmatch(v):
            raise PieceError(f"{w} is a name: letters, digits and _, starting with a letter")
        if t == "address" and (not v or any(c.isspace() for c in v)):
            raise PieceError(f"{w} is an address without spaces")
        if p.get("charset") == "font":
            bad = [c for c in v if c.upper() not in GLYPHS]
            if bad:
                raise PieceError(f"{w}: block letters have A to Z, 0 to 9 and spaces, not {bad[0]!r}")
        return v
    if t in ("number", "int"):
        if not _num(v) or (t == "int" and not isinstance(v, int)):
            raise PieceError(f"{w} is a {'whole ' if t == 'int' else ''}number")
        lo, hi = p.get("min"), p.get("max")
        if (lo is not None and v < lo) or (hi is not None and v > hi):
            raise PieceError(f"{w} is {lo} to {hi}")
        return v
    if t == "bool":
        if not isinstance(v, bool):
            raise PieceError(f"{w} is true or false")
        return v
    if t == "colour":
        if not isinstance(v, str) or not _COLOUR.fullmatch(v):
            raise PieceError(f"{w} is a colour \"#rrggbb\"")
        return v
    if t == "choice":
        if v not in p["choices"]:
            raise PieceError(f"{w} is one of {', '.join(p['choices'])}")
        return v
    if t == "point":
        if v is None and p.get("default", 0) is None:
            return v  # none: the template's $if leaves the part out
        if not isinstance(v, list) or len(v) != 3 or not all(_num(c) for c in v):
            raise PieceError(f"{w} is a place [x, y, z] in metres")
        return v
    if t == "points":
        lo, hi = p.get("min_items", 0), p.get("max_items", 64)
        if not isinstance(v, list) or not lo <= len(v) <= hi:
            raise PieceError(f"{w} lists {lo} to {hi} places")
        for j, pt in enumerate(v):
            if not isinstance(pt, list) or len(pt) != 3 or not all(_num(c) for c in pt):
                raise PieceError(f"{w}[{j}] is a place [x, y, z] in metres")
        return v
    if t in ("spawn", "piece") and v == "" and not default and not p.get("optional"):
        raise PieceError(f"{w}: pick a {'spawn point' if t == 'spawn' else 'piece'}")
    if t == "spawn":
        if not isinstance(v, str):
            raise PieceError(f"{w} names a spawn point")
        if v and ctx is not None and v not in ctx.spawns:
            raise PieceError(f"{w}: no spawn point {v!r} (add a spawn point piece or a spawn)")
        return v
    if t == "piece":
        if not isinstance(v, str):
            raise PieceError(f"{w} names another piece")
        if v and ctx is not None:
            kind = ctx.kinds.get(v)
            if kind is None:
                raise PieceError(f"{w}: no piece {v!r}")
            if "kinds" in p and kind not in p["kinds"]:
                raise PieceError(f"{w}: {v!r} is a {kind}, not a {' or '.join(p['kinds'])}")
            if "answers" in p and p["answers"] not in lib.templates[kind].get("answers", []):
                raise PieceError(f"{w}: a {kind} can't {p['answers'].replace('_', ' ')}")
        return v
    if t == "avatar":
        if not isinstance(v, str) or not _AVATAR.fullmatch(v):
            raise PieceError(f"{w} is a built-in look such as \"builtin:bo\"")
        return v
    if t == "sound":
        if v not in lib.sounds:
            raise PieceError(f"{w} is one of the built-in sounds: {', '.join(lib.sounds)}")
        return v
    if t == "lines":
        lo, hi, most = p.get("min_items", 1), p.get("max_items", 16), p.get("max_length", 160)
        if not isinstance(v, list) or not lo <= len(v) <= hi or not all(
                isinstance(s, str) and len(s) <= most for s in v):
            raise PieceError(f"{w} lists {lo} to {hi} lines of at most {most} characters")
        return v
    if t == "questions":
        hi = p.get("max_items", 20)
        if not isinstance(v, list) or not 1 <= len(v) <= hi:
            raise PieceError(f"{w} lists 1 to {hi} questions")
        for j, q in enumerate(v):
            qw = f"{w}[{j}]"
            if not isinstance(q, dict) or set(q) != {"q", "answers", "correct"}:
                raise PieceError(f"{qw} is {{\"q\", \"answers\", \"correct\"}}")
            if not isinstance(q["q"], str) or not 1 <= len(q["q"]) <= 160:
                raise PieceError(f"{qw}.q is a question of 1 to 160 characters")
            a = q["answers"]
            if not isinstance(a, list) or not 2 <= len(a) <= 4 or not all(
                    isinstance(s, str) and 1 <= len(s) <= 60 for s in a):
                raise PieceError(f"{qw}.answers lists 2 to 4 answers of 1 to 60 characters")
            if not isinstance(q["correct"], int) or isinstance(q["correct"], bool) or not 0 <= q["correct"] < len(a):
                raise PieceError(f"{qw}.correct is the number of the right answer, from 0")
        return v
    # steps
    hi = p.get("max_items", MAX_STEPS)
    if not isinstance(v, list) or len(v) > hi:
        raise PieceError(f"{w} lists at most {hi} steps")
    for j, step in enumerate(v):
        sw = f"{w}[{j}]"
        if not isinstance(step, dict) or step.get("do") not in lib.steps:
            raise PieceError(f"{sw}.do is one of {', '.join(lib.steps)}")
        sd = lib.steps[step["do"]]
        fields = {f["name"]: f for f in sd.get("fields", [])}
        unknown = sorted(set(step) - {"do", *fields})
        if unknown:
            raise PieceError(f"{sw}: unknown key {unknown[0]!r}")
        if sd.get("player") and not p.get("player"):
            raise PieceError(f"{sw}: {step['do']} needs a visitor, and nobody is there when this happens")
        for fname, f in fields.items():
            if fname not in step:
                raise PieceError(f"{sw}.{fname} is required")
            _value(f, step[fname], f"{sw}.{fname}", lib, ctx)
    return v


def _settings(t: dict, piece: dict, w: str, lib: Library, ctx: _Ctx) -> dict:
    given = piece.get("settings", {})
    if not isinstance(given, dict):
        raise PieceError(f"{w}.settings must be an object")
    params = {p["name"]: p for p in t["params"]}
    unknown = sorted(set(given) - set(params))
    if unknown:
        raise PieceError(f"{w}.settings: a {t['kind']} has no setting {unknown[0]!r}")
    out = {}
    for name, p in params.items():
        v = given[name] if name in given else copy.deepcopy(p["default"])
        out[name] = _value(p, v, f"{w}.settings.{name}", lib, ctx)
    return out


def check_pieces(doc: dict, lib: Library | None = None) -> None:
    """Checks pieces[] (kinds, names, places, settings); expand() does too."""
    _entries(doc, lib or load_library())


def _entries(doc: dict, lib: Library) -> list[tuple[dict, dict, dict]]:
    pieces = doc.get("pieces", [])
    if not isinstance(pieces, list) or len(pieces) > MAX_PIECES:
        raise PieceError(f"pieces lists at most {MAX_PIECES} pieces")
    spawns = {s.get("name") for s in doc.get("spawns", []) if isinstance(s, dict)}
    spawns |= {p.get("name") for p in pieces if isinstance(p, dict) and p.get("kind") == "spawn"}
    ctx = _Ctx(pieces, spawns, lib)
    names, out = set(), []
    for i, piece in enumerate(pieces):
        w = f"pieces[{i}]"
        if not isinstance(piece, dict):
            raise PieceError(f"{w} must be an object")
        unknown = sorted(set(piece) - {"kind", "name", "position", "yaw", "settings"})
        if unknown:
            raise PieceError(f"{w}: unknown key {unknown[0]!r}")
        kind = piece.get("kind")
        if kind not in lib.templates:
            raise PieceError(f"{w}.kind {kind!r} is not in the piece library (made by a newer kit?)")
        t = lib.templates[kind]
        name = piece.get("name")
        if not isinstance(name, str) or not _LOGIC_NAME.fullmatch(name) or len(name) > MAX_NAME:
            raise PieceError(f"{w}.name is letters, digits and _, starting with a letter, at most {MAX_NAME} long")
        if name in names:
            raise PieceError(f"{w}.name {name!r} is used twice")
        names.add(name)
        w = f"pieces[{i}] ({name})"
        pos = piece.get("position")
        if not isinstance(pos, list) or len(pos) != 3 or not all(_num(c) for c in pos):
            raise PieceError(f"{w}.position must be [x, y, z] in metres")
        yaw = piece.get("yaw", 0)
        if not _num(yaw) or not -360 <= yaw <= 360:
            raise PieceError(f"{w}.yaw is degrees, -360 to 360")
        if t.get("yaw_step") == 90 and yaw % 90:
            raise PieceError(f"{w}.yaw: a {kind} turns in quarter turns (0, 90, 180 or 270)")
        out.append((piece, t, _settings(t, piece, w, lib, ctx)))
    return out


# ---------------------------------------------------------------------------
# Substitution
# ---------------------------------------------------------------------------


def _turn(yaw) -> tuple[float, float]:
    """cos and sin of yaw degrees; exact on quarter turns."""
    if yaw % 90 == 0:
        q = int(round(yaw / 90)) % 4
        return ((1.0, 0.0), (0.0, 1.0), (-1.0, 0.0), (0.0, -1.0))[q]
    a = math.radians(yaw)
    return math.cos(a), math.sin(a)


def _rotate(d, yaw) -> tuple[float, float, float]:
    """An offset turned by yaw about +Y (Godot's rotation: +X turns to -Z)."""
    c, s = _turn(yaw)
    dx, dy, dz = float(d[0]), float(d[1]), float(d[2])
    return dx * c + dz * s, dy, dz * c - dx * s


def _norm_yaw(v: float) -> float:
    while v >= 360:
        v -= 360
    while v < 0:
        v += 360
    return v


def _is_op(key: str) -> bool:
    """An operator key ("$at"), not a substituted one ("${name}_door")."""
    return key.startswith("$") and not key.startswith("${")


def _text(v, w: str) -> str:
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, str)):
        return str(v)
    if isinstance(v, float):
        return repr(v)
    raise PieceError(f"{w}: a list or object can't go inside text")


class _Expander:
    def __init__(self, lib: Library, piece: dict, settings: dict, w: str) -> None:
        self.lib, self.w = lib, w
        self.pos = piece["position"]
        self.yaw = piece.get("yaw", 0)
        self.name = piece["name"]
        self.models: dict[str, bytes] = {}
        self.extra: list[dict] = []  # build parts the When/Then steps bring
        self.base = {"name": self.name, "kind": piece["kind"], "x": self.pos[0], "y": self.pos[1],
                     "z": self.pos[2], "yaw": self.yaw, "position": list(self.pos), **settings}

    def lookup(self, path: str, env: dict):
        parts = path.split(".")
        if parts[0] not in env:
            raise PieceError(f"{self.w}: the template uses ${{{path}}}, which it does not have")
        v = env[parts[0]]
        for part in parts[1:]:
            if part == "count" and isinstance(v, list):
                v = len(v)
            elif isinstance(v, list) and part.isdigit() and int(part) < len(v):
                v = v[int(part)]
            elif isinstance(v, dict) and part in v:
                v = v[part]
            else:
                raise PieceError(f"{self.w}: ${{{path}}} has no {part!r}")
        return copy.deepcopy(v)

    def string(self, s: str, env: dict):
        m = _FULL.fullmatch(s)
        if m:
            return self.lookup(m.group(1), env)
        if "${" not in s:
            return s
        return _PART.sub(lambda mm: _text(self.lookup(mm.group(1), env), self.w), s)

    def point(self, v, env: dict, what: str) -> list:
        v = self.value(v, env)
        if not isinstance(v, list) or len(v) != 3 or not all(_num(c) for c in v):
            raise PieceError(f"{self.w}: {what} needs [x, y, z]")
        return v

    def truthy(self, v) -> bool:
        if isinstance(v, bool):
            return v
        if v is None:
            return False
        if _num(v):
            return v != 0
        return len(v) > 0

    def op(self, d: dict, env: dict):
        if "$at" in d:
            off = self.point(d["$at"], env, "$at")
            if "from" in d:
                base = self.point(d["from"], env, "$at from")
                return [r(float(base[k]) + float(off[k])) for k in range(3)]
            o = _rotate(off, self.yaw)
            return [r(float(self.pos[k]) + o[k]) for k in range(3)]
        if "$dir" in d:
            o = _rotate(self.point(d["$dir"], env, "$dir"), self.yaw)
            return [r(v) for v in o]
        if "$box" in d:
            b = self.value(d["$box"], env)
            if not isinstance(b, list) or len(b) != 2:
                raise PieceError(f"{self.w}: $box needs [[x, y, z], [x, y, z]]")
            lo, hi = self.point(b[0], env, "$box"), self.point(b[1], env, "$box")
            if "from" in d:
                base = self.point(d["from"], env, "$box from")
                corners = [(x, z) for x in (lo[0], hi[0]) for z in (lo[2], hi[2])]
                xs = [r(float(base[0]) + float(x)) for x, _ in corners]
                zs = [r(float(base[2]) + float(z)) for _, z in corners]
                y0, y1 = r(float(base[1]) + float(lo[1])), r(float(base[1]) + float(hi[1]))
            else:
                pts = [_rotate((x, 0, z), self.yaw) for x in (lo[0], hi[0]) for z in (lo[2], hi[2])]
                xs = [r(float(self.pos[0]) + p[0]) for p in pts]
                zs = [r(float(self.pos[2]) + p[2]) for p in pts]
                y0, y1 = r(float(self.pos[1]) + float(lo[1])), r(float(self.pos[1]) + float(hi[1]))
            return {"lo": [min(xs), y0, min(zs)], "hi": [max(xs), y1, max(zs)]}
        if "$yaw" in d:
            dv = self.value(d["$yaw"], env)
            return r(_norm_yaw(float(self.yaw) + float(dv)))
        if "$sum" in d or "$mul" in d:
            items = self.value(d.get("$sum", d.get("$mul")), env)
            if not isinstance(items, list) or not items or not all(_num(v) for v in items):
                raise PieceError(f"{self.w}: $sum and $mul take a list of numbers")
            acc = float(items[0])
            for v in items[1:]:
                acc = acc + float(v) if "$sum" in d else acc * float(v)
            return r(acc)
        if "$if" in d:
            v = self.lookup(d["$if"], env)
            if "is" in d:
                hit = v == self.value(d["is"], env)
            elif "not" in d:
                hit = v != self.value(d["not"], env)
            else:
                hit = self.truthy(v)
            if hit:
                return self.value(d["then"], env) if "then" in d else True
            return self.value(d["else"], env) if "else" in d else MISSING
        if "$lookup" in d:
            key = _text(self.lookup(d["$lookup"], env), self.w)
            table = d.get("in")
            if not isinstance(table, dict) or key not in table:
                raise PieceError(f"{self.w}: $lookup {d['$lookup']} has no {key!r}")
            return self.value(table[key], env)
        if "$library" in d:
            return self.lib.file(self.value(d["$library"], env))
        raise PieceError(f"{self.w}: unknown operator {next(iter(d))!r}")

    def value(self, v, env: dict):
        if isinstance(v, str):
            return self.string(v, env)
        if isinstance(v, list):
            return self.list(v, env)
        if isinstance(v, dict):
            if any(_is_op(k) and k != "$model" for k in v):
                return self.op(v, env)
            out = {}
            for k, item in v.items():
                if k == "$model":
                    continue
                val = self.value(item, env)
                if val is not MISSING:
                    out[self.string(k, env)] = val
            if "$model" in v:
                out.update(self.model(v["$model"], env, out.get("name", "model")))
            return out
        return copy.deepcopy(v)

    def list(self, items: list, env: dict) -> list:
        out = []
        for item in items:
            if isinstance(item, dict) and "$each" in item:
                values = self.lookup(item["$each"], env)
                if not isinstance(values, list):
                    raise PieceError(f"{self.w}: $each {item['$each']} is not a list")
                for i, v in enumerate(values):
                    sub = {**env, item.get("as", "item"): v, "i": i, "n": i + 1}
                    val = self.value(item["do"], sub)
                    if val is not MISSING:
                        out.append(val)
                continue
            if isinstance(item, dict) and "$steps" in item:
                out.extend(self.steps(item["$steps"], env))
                continue
            val = self.value(item, env)
            if val is not MISSING:
                out.append(val)
        return out

    def steps(self, param: str, env: dict) -> list:
        steps = self.lookup(param, env)
        player = bool(env.get("$player_" + param, False))
        out = []
        for step in steps:
            sd = self.lib.steps[step["do"]]
            sub = {**self.base, "owner": self.name, "player": player,
                   **{k: v for k, v in step.items() if k != "do"}}
            out.extend(self.list(sd["do"], sub))
            if "build" in sd:
                self.extra.append(self.value(sd["build"], sub))
        return out

    def model(self, spec, env: dict, name: str) -> dict:
        spec = self.value(spec, env)
        return make_model(spec, f"{MODELS_DIR}/{self.name}/{name}.vox", self.models, self.w)


def make_model(spec, file: str, models: dict, w: str) -> dict:
    """A generated model: boxes and block letters of cubes in a palette.
    Writes the .vox into `models` and returns the entry fields (file, voxel,
    bounds, materials) a prop or set model needs."""
    if not isinstance(spec, dict) or set(spec) - {"voxel", "colours", "materials", "boxes", "letters"}:
        raise PieceError(f"{w}: a $model has voxel, colours, materials, boxes and letters")
    voxel = spec.get("voxel")
    if voxel not in MODEL_VOXELS:
        raise PieceError(f"{w}: a $model's voxel is one of {', '.join(map(str, MODEL_VOXELS))}")
    colours = spec.get("colours")
    if not isinstance(colours, list) or not 1 <= len(colours) <= 255 or not all(
            isinstance(c, str) and _COLOUR.fullmatch(c) for c in colours):
        raise PieceError(f"{w}: a $model lists its colours as \"#rrggbb\"")
    cells: dict[tuple[int, int, int], int] = {}

    def fill(lo, hi, c) -> None:
        if not (isinstance(c, int) and not isinstance(c, bool) and 1 <= c <= len(colours)):
            raise PieceError(f"{w}: a $model box's colour is a number of its colours, from 1")
        for x in range(lo[0], hi[0]):
            for y in range(lo[1], hi[1]):
                for z in range(lo[2], hi[2]):
                    cells[(x, y, z)] = c

    for b in spec.get("boxes", []):
        if not (isinstance(b, list) and len(b) == 3 and all(
                isinstance(p, list) and len(p) == 3 and all(isinstance(v, int) and not isinstance(v, bool) for v in p)
                for p in b[:2])):
            raise PieceError(f"{w}: a $model box is [[x, y, z], [x, y, z], colour] in cubes")
        if any(b[1][a] - b[0][a] > MODEL_MAX_SIDE for a in range(3)):
            raise PieceError(f"{w}: a $model is at most {MODEL_MAX_SIDE} cubes a side")
        fill(b[0], b[1], b[2])
    if "letters" in spec:
        lt = spec["letters"]
        if not isinstance(lt, dict) or set(lt) - {"text", "colour", "at", "depth", "plane", "centre"}:
            raise PieceError(f"{w}: $model letters have text, colour, at, depth, plane and centre")
        text, c = lt.get("text", ""), lt.get("colour", 1)
        at, depth, plane = lt.get("at", [0, 0, 0]), lt.get("depth", 1), lt.get("plane", "up")
        if not isinstance(text, str) or any(ch.upper() not in GLYPHS for ch in text):
            raise PieceError(f"{w}: block letters have A to Z, 0 to 9 and spaces")
        if not (isinstance(at, list) and len(at) == 3 and all(isinstance(v, int) and not isinstance(v, bool)
                                                              for v in at)
                and isinstance(depth, int) and not isinstance(depth, bool) and depth >= 1 and plane in ("up", "flat")):
            raise PieceError(f"{w}: $model letters need at [x, y, z] in cubes, depth from 1 and plane up or flat")
        rows = text_rows(text) if text else []
        width = len(rows[0]) if rows else 0
        x0 = at[0] - width // 2 if lt.get("centre", True) else at[0]
        for row_i, row in enumerate(rows):
            for col, ch in enumerate(row):
                if ch != "#":
                    continue
                x = x0 + col
                if plane == "up":
                    y = at[1] + (FONT_HEIGHT - 1 - row_i)
                    fill((x, y, at[2]), (x + 1, y + 1, at[2] + depth), c)
                else:
                    z = at[2] + row_i
                    fill((x, at[1], z), (x + 1, at[1] + depth, z + 1), c)
    if not cells:
        raise PieceError(f"{w}: a $model has no cubes")
    keys = list(cells)
    lo = [min(k[a] for k in keys) for a in range(3)]
    hi = [max(k[a] for k in keys) + 1 for a in range(3)]
    size = [hi[a] - lo[a] for a in range(3)]
    if max(size) > MODEL_MAX_SIDE:
        raise PieceError(f"{w}: a $model is at most {MODEL_MAX_SIDE} cubes a side")
    sx, sy, sz = size
    v = np.zeros((sx, sy, sz), dtype=np.uint8)
    for (x, y, z), c in cells.items():
        v[x - lo[0], y - lo[1], z - lo[2]] = c
    cubes = v[:, :, ::-1].transpose(0, 2, 1)  # (X, Y, Z-up) with Y rising as z falls, as grid_to_vox
    corner = (lo[0], -lo[2] - sz, lo[1])
    rgba = [tuple(int(h[j:j + 2], 16) for j in (1, 3, 5)) + (255,) for h in colours]
    from voxspace import write_vox_world
    models[file] = write_vox_world(cubes, corner, rgba)
    entry = {"file": file, "voxel": voxel,
             "bounds": {"lo": [r(lo[a] * voxel) for a in range(3)], "hi": [r(hi[a] * voxel) for a in range(3)]}}
    if spec.get("materials"):
        entry["materials"] = spec["materials"]
    return entry


# ---------------------------------------------------------------------------
# Expansion
# ---------------------------------------------------------------------------


def _merge_map(into: dict, items: dict, what: str, w: str) -> None:
    for k, v in items.items():
        if k in into and into[k] != v:
            raise PieceError(f"{w}: {what} {k!r} is made twice (another piece or the source has it)")
        into[k] = v


def file_bytes(v) -> bytes:
    """A file of a piece's build: bytes as they are, anything else as JSON."""
    if isinstance(v, bytes):
        return v
    return (json.dumps(v, indent=2) + "\n").encode()


def expand(doc: dict, folder: Path | None = None, lib: Library | None = None) -> Expansion:
    """The source with its pieces expanded (see the module's notes)."""
    out = copy.deepcopy(doc)
    out.pop("pieces", None)
    out.pop("editor", None)
    for p in out.get("props", []):
        if isinstance(p, dict):
            p.pop("stamp", None)
    if not doc.get("pieces"):
        return Expansion(out)
    lib = lib or load_library()
    entries = _entries(doc, lib)
    rules: dict = {}
    files: dict[str, object] = {}
    models: dict[str, bytes] = {}
    min_app = ""
    logic = out.setdefault("logic", {})
    for piece, t, settings in entries:
        w = f"piece {piece['name']}"
        ex = _Expander(lib, piece, settings, w)
        env = dict(ex.base)
        for p in t["params"]:
            if p["type"] == "steps":
                env["$player_" + p["name"]] = bool(p.get("player"))
        for k, v in t.get("values", {}).items():
            env[k] = ex.value(v, env)  # values worked out from the settings, in order
        parts = [ex.value(t["build"], env)]
        parts += ex.extra
        models.update(ex.models)
        if t.get("min_app") and (not min_app or _version(t["min_app"]) > _version(min_app)):
            min_app = t["min_app"]
        for part in parts:
            for k in LIST_KEYS:
                if k in part:
                    out.setdefault(k, []).extend(part[k])
            for k, v in part.get("logic", {}).items():
                if k == "hud":
                    logic.setdefault("hud", []).extend(v)
                elif k in LOGIC_SECTIONS:
                    _merge_map(logic.setdefault(k, {}), v, f"logic.{k}", w)
                else:
                    raise PieceError(f"{w}: logic.{k} can't come from a piece")
            if "nav" in part and "nav" not in out:
                out["nav"] = part["nav"]
            for k, v in part.get("rules", {}).items():
                if k in RULES_MAPS:
                    _merge_map(rules.setdefault(k, {}), v, f"rules {k}", w)
                elif k in RULES_LISTS:
                    lst = rules.setdefault(k, [])
                    lst.extend(x for x in v if x not in lst)
                elif k == "rules":
                    rules.setdefault("rules", []).extend(v)
                else:
                    raise PieceError(f"{w}: rules.{k} can't come from a piece")
            _merge_map(files, part.get("files", {}), "file", w)
    if min_app:
        old = logic.get("min_app")
        if not old or _version(min_app) > _version(old):
            logic["min_app"] = min_app
    if not logic:
        out.pop("logic")
    written = {k: file_bytes(v) for k, v in files.items()}
    if rules:
        doc_rules = {"format": RULES_FORMAT, **{k: rules[k] for k in RULES_ORDER if rules.get(k)}}
        written["logic/" + PIECES_RULES] = file_bytes(doc_rules)
        own = Path(folder) / RULES_FILE if folder is not None else None
        if own is not None and own.exists():
            try:
                include = json.loads(own.read_text(encoding="utf-8")).get("include", [])
            except (json.JSONDecodeError, AttributeError):
                include = []
            if PIECES_RULES not in include:
                raise PieceError(f"{RULES_FILE} must list \"{PIECES_RULES}\" in include, so the pieces' rules run")
        else:
            written[RULES_FILE] = file_bytes({"format": RULES_FORMAT, "include": [PIECES_RULES]})
    return Expansion(out, models, dict(sorted(written.items())), min_app)


def golden(exp: Expansion) -> dict:
    """An expansion as the goldens keep it: the document, and each file and
    model as its JSON or its SHA-256."""
    import hashlib

    def one(data: bytes):
        try:
            return {"json": json.loads(data.decode())}
        except (UnicodeDecodeError, json.JSONDecodeError):
            return {"sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)}

    return {"doc": exp.doc, "files": {k: one(v) for k, v in exp.files.items()},
            "models": {k: one(v) for k, v in sorted(exp.models.items())}}


def example_doc(kind: str, lib: Library | None = None) -> dict:
    """A small source holding one piece as its template's example (and the
    pieces it names), for goldens and logic tests."""
    lib = lib or load_library()
    t = lib.templates[kind]
    ex = t["example"]
    pieces = [{"kind": kind, "name": ex.get("name", kind), "position": ex.get("position", [0, 0, 0]),
               **({"yaw": ex["yaw"]} if "yaw" in ex else {}), "settings": ex.get("settings", {})}]
    pieces += ex.get("with", [])
    doc = {"format": "webspace-voxspace", "version": 9, "manifest": {"title": t["title"]},
           "layers": [{"name": "ground", "file": "voxels/ground.vox", "voxel": 0.5,
                       "bounds": {"lo": [-16.0, -0.5, -16.0], "hi": [16.0, 0.0, 16.0]}}],
           "spawns": [{"name": "start", "position": [0.0, 0.0, 8.0]}], "pieces": pieces}
    return copy.deepcopy(doc)  # never hand out the cached library's own lists


# ---------------------------------------------------------------------------
# The server's copy of the library and the goldens
# ---------------------------------------------------------------------------

SERVER_COPY = Path(__file__).resolve().parents[2] / "server" / "internal" / "pieces" / "library"
# The app's copy (0.4.0 M23-C): the templates and steps the editor's
# Pieces sheet and inspector read, and the block font its previews draw.
APP_COPY = Path(__file__).resolve().parents[2] / "client" / "creator" / "pieces"
GOLDENS = LIBRARY / "goldens"


def font_json() -> bytes:
    """The block font ($model letters) for the app's piece previews."""
    return (json.dumps({"height": FONT_HEIGHT, "glyphs": {k: list(v) for k, v in GLYPHS.items()}},
                       indent=1, sort_keys=True) + "\n").encode()


def outputs(lib: Library | None = None) -> dict[Path, bytes]:
    """What `build.py pieces` writes: the server's copy of the library
    (templates, steps, sounds), the app's (templates, steps, font) and a
    golden per template's example."""
    lib = lib or load_library()
    out: dict[Path, bytes] = {}
    for path in sorted(LIBRARY.glob("*.json")) + sorted((LIBRARY / "sounds").glob("*.wav")):
        out[SERVER_COPY / path.relative_to(LIBRARY)] = path.read_bytes()
    for path in sorted(LIBRARY.glob("*.json")):
        out[APP_COPY / path.name] = path.read_bytes()
    out[APP_COPY / "font.json"] = font_json()
    for kind in sorted(lib.templates):
        exp = expand(example_doc(kind, lib), None, lib)
        out[GOLDENS / f"{kind}.json"] = (json.dumps(golden(exp), indent=2) + "\n").encode()
    return out


def main(argv: list[str] | None = None) -> int:
    import argparse
    ap = argparse.ArgumentParser(description="Writes the server's and the app's copies of the piece library and the goldens.")
    ap.add_argument("--check", action="store_true", help="fail when a file is out of date instead of writing it")
    args = ap.parse_args(argv)
    want = outputs()
    stale = []
    for folder in (SERVER_COPY, SERVER_COPY / "sounds", APP_COPY, GOLDENS):
        for path in sorted(folder.glob("*")) if folder.exists() else []:
            if path.is_file() and path not in want and path.suffix not in (".import", ".uid"):
                stale.append(path)
                if not args.check:
                    path.unlink()
    for path, data in want.items():
        if not path.exists() or path.read_bytes() != data:
            stale.append(path)
            if not args.check:
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(data)
    root = Path(__file__).resolve().parents[2]
    for path in stale:
        print(f"{'stale' if args.check else 'wrote'}: {path.relative_to(root).as_posix()}")
    if args.check and stale:
        print("run: python tools/build.py pieces", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
