"""Portal styles (v0.3 M16, docs/portals.md#styles): the "ws:portal_style"
extras a generator or voxspace.json `portals[].style` puts on an OMI_link
node. The allowed values match docs/schemas/portal-style.schema.json, the
server's portalstyle package and the app's PortalStyle (tests compare them).

The kit refuses a style that `wsd validate` would refuse, so a generated
space always validates. Keys it does not know are kept (a newer app may
draw them).
"""
from __future__ import annotations

import posixpath
import re

EXTRA = "ws:portal_style"
FRAMES = ("none", "arch", "ring", "door", "gate")
SURFACES = ("none", "clear", "swirl", "shimmer", "stars", "fire", "preview")
PARTICLES = ("none", "sparkles", "embers", "snow", "bubbles", "leaves")
TRANSITIONS = ("fade", "iris", "warp", "white", "ink")
ARRIVES = ("none", "ring", "sparkle")
SOUNDS = ("none", "chimes", "hum", "wind", "water")
ENTER_SOUNDS = ("none", "whoosh", "bell", "pop")
KEYS = ("frame", "surface", "texture", "scroll", "particles", "sound", "enter_sound", "transition", "arrive",
        "color", "label")
MAX_LABEL = 48
MAX_PATH = 256
MAX_SCROLL = 4.0
TEXTURES = (".png", ".jpg", ".jpeg", ".ktx2")
_COLOR = re.compile(r"^#[0-9a-fA-F]{6}$")
_ENUMS = {"frame": FRAMES, "surface": SURFACES, "particles": PARTICLES, "transition": TRANSITIONS,
          "arrive": ARRIVES}


def check(style) -> list[str]:
    """Problems with a style (empty when it is good), each naming its key."""
    if not isinstance(style, dict):
        return ["must be an object"]
    out = []
    for key in sorted(style):
        v = style[key]
        if key in _ENUMS:
            if v not in _ENUMS[key]:
                out.append(f"{key} {v!r} is not one of {', '.join(_ENUMS[key])}")
        elif key in ("sound", "enter_sound"):
            built_in = SOUNDS if key == "sound" else ENTER_SOUNDS
            if not isinstance(v, str) or (v not in built_in and not (v.lower().endswith(".ogg") and inside(v))):
                out.append(f"{key} {v!r} is neither a built-in sound ({', '.join(built_in)}) nor an .ogg file "
                           "inside the space folder")
        elif key == "texture":
            if not isinstance(v, str) or not inside(v) or not v.lower().endswith(TEXTURES):
                out.append(f"texture {v!r} must be a .png, .jpg or .ktx2 file inside the space folder")
        elif key == "scroll":
            if not (isinstance(v, list) and len(v) == 2 and all(_number(x) for x in v)):
                out.append("scroll must be two numbers [x, y]")
            elif max(abs(x) for x in v) > MAX_SCROLL:
                out.append(f"scroll must stay within ±{MAX_SCROLL:g} repeats a second")
        elif key == "color":
            if not isinstance(v, str) or not _COLOR.fullmatch(v):
                out.append(f"color {v!r} must look like #8fb6ff")
        elif key == "label":
            if not isinstance(v, str):
                out.append("label must be text")
            elif len(v) > MAX_LABEL:
                out.append(f"label is {len(v)} characters, at most {MAX_LABEL}")
    return out


def inside(path: str) -> bool:
    """A relative path that stays inside the space folder."""
    if not path or len(path.encode()) > MAX_PATH or path.startswith("/") or "\\" in path or "://" in path:
        return False
    p = posixpath.normpath(path)
    return p != ".." and not p.startswith("../")


def _number(x) -> bool:
    return isinstance(x, (int, float)) and not isinstance(x, bool)
