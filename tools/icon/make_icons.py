"""Draws the Android launcher icon layers (Android review U10) into client/icon/.

Android 8+ builds the icon from a foreground and a background layer, each
432x432 with the visible part inside the middle 66% (any mask shape: circle,
squircle, rounded square). Android 13+ themed icons tint the monochrome
layer's alpha. The cube matches client/icon.png.

    pip install pillow
    python tools/icon/make_icons.py

The PNGs are committed (small, plain git, see .gitattributes); rerun this
after changing the drawing.
"""

from pathlib import Path

from PIL import Image, ImageDraw

OUT = Path(__file__).resolve().parents[2] / "client" / "icon"
SIZE = 432
SS = 4  # supersampling for smooth edges

TOP = (0x7A, 0xA9, 0xFF)
LEFT = (0x45, 0x6F, 0xD0)
RIGHT = (0x2E, 0x52, 0xA8)
EDGE = (0xE8, 0xF0, 0xFF)
SKY_TOP = (0x14, 0x1E, 0x3D)
SKY_BOTTOM = (0x24, 0x42, 0x8C)


def cube_points(scale: float) -> dict[str, tuple[float, float]]:
    """Corners of the cube, centred, `scale` = half its width in pixels."""
    c = SIZE * SS / 2
    w = scale * SS
    h = w * 0.577  # isometric: edges at 30 degrees
    return {
        "top": (c, c - 2 * h), "ul": (c - w, c - h), "ur": (c + w, c - h), "mid": (c, c),
        "ll": (c - w, c + h), "lr": (c + w, c + h), "bottom": (c, c + 2 * h),
    }


def faces(p: dict) -> list[tuple[list, str]]:
    return [
        ([p["top"], p["ur"], p["mid"], p["ul"]], "top"),
        ([p["ul"], p["mid"], p["bottom"], p["ll"]], "left"),
        ([p["mid"], p["ur"], p["lr"], p["bottom"]], "right"),
    ]


def edges(p: dict) -> list[tuple]:
    return [(p["top"], p["ur"]), (p["ur"], p["lr"]), (p["lr"], p["bottom"]), (p["bottom"], p["ll"]),
            (p["ll"], p["ul"]), (p["ul"], p["top"]), (p["ul"], p["mid"]), (p["ur"], p["mid"]), (p["mid"], p["bottom"])]


def down(img: Image.Image) -> Image.Image:
    return img.resize((SIZE, SIZE), Image.Resampling.LANCZOS)


# The cube spans 40% of the layer width, well inside the 66% safe circle
# (its corners reach 70% of that circle's radius).
HALF = SIZE * 0.20
LINE = round(SIZE * 0.016 * SS)


def foreground() -> Image.Image:
    img = Image.new("RGBA", (SIZE * SS, SIZE * SS), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    p = cube_points(HALF)
    colours = {"top": TOP, "left": LEFT, "right": RIGHT}
    for poly, name in faces(p):
        d.polygon(poly, fill=colours[name] + (255,))
    for a, b in edges(p):
        d.line([a, b], fill=EDGE + (255,), width=LINE, joint="curve")
    for q in p.values():  # round the corners where lines meet
        r = LINE / 2
        d.ellipse([q[0] - r, q[1] - r, q[0] + r, q[1] + r], fill=EDGE + (255,))
    return down(img)


def background() -> Image.Image:
    img = Image.new("RGB", (SIZE, SIZE))
    px = img.load()
    for y in range(SIZE):
        t = y / (SIZE - 1)
        c = tuple(round(a + (b - a) * t) for a, b in zip(SKY_TOP, SKY_BOTTOM))
        for x in range(SIZE):
            px[x, y] = c
    return img


def monochrome() -> Image.Image:
    """Alpha only: faces at three strengths, edges cut out between them."""
    img = Image.new("RGBA", (SIZE * SS, SIZE * SS), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    p = cube_points(HALF)
    alpha = {"top": 255, "left": 190, "right": 125}
    for poly, name in faces(p):
        d.polygon(poly, fill=(255, 255, 255, alpha[name]))
    for a, b in edges(p)[6:]:  # inner edges only: gaps between the faces
        d.line([a, b], fill=(0, 0, 0, 0), width=LINE)
    return down(img)


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    foreground().save(OUT / "adaptive_foreground.png")
    background().save(OUT / "adaptive_background.png")
    monochrome().save(OUT / "adaptive_monochrome.png")
    print(f"wrote {OUT}")


if __name__ == "__main__":
    main()
