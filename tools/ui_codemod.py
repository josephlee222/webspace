"""Rewrites the app's GDScript when the UI kit renames something (0.4.0 M26).

    python tools/ui_codemod.py steps radii text tones   # the M26-A renames
    python tools/ui_codemod.py --check steps            # exit 1 if anything is left

Each rule set is a list of (pattern, replacement) regular expressions run
over every .gd file under client/ (addons skipped), in order. A set is safe
to run twice: once its old names are gone it changes nothing. UiLint keeps
the old names from coming back in views (old_step_name, raw_label_variation).
Standard library only.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CLIENT = ROOT / "client"
SKIP = {"addons", ".godot"}
# Files that define the names the rules rewrite (the pane format keeps its
# own step names).
SKIP_FILES = {"ui/tokens.gd"}

# Box gap names (ThemeBuilder.GAPS before M26) and padding sizes, as steps.
GAP_STEPS = {
    "Flush": "none", "Tight": "xxs", "Snug": "xs", "Cozy": "md", "Loose": "lg",
    "Airy": "xl", "Roomy": "2xl", "Wide": "3xl", "Vast": "4xl",
}
PAD_STEPS = {"4": "xs", "8": "sm", "12": "md", "16": "lg", "20": "xl", "24": "2xl", "32": "3xl", "40": "4xl"}
_GAP = "|".join(GAP_STEPS)

# Label variations (before M26) as a text role and tone.
LABEL_ROLES = {
    "TitleLabel": ("title", "neutral"), "SubtitleLabel": ("subtitle", "neutral"),
    "HeadingLabel": ("heading", "neutral"), "MutedLabel": ("small", "neutral"),
    "CaptionLabel": ("caption", "neutral"), "GoodCaptionLabel": ("caption", "good"),
    "DangerLabel": ("small", "danger"), "LinkLabel": ("body", "accent"), "MonoLabel": ("mono", "neutral"),
}
# Old variation names that are still variations, under their new names.
LABEL_RENAMES = {
    "MutedLabel": "SmallLabel", "GoodCaptionLabel": "CaptionGoodLabel", "DangerLabel": "SmallDangerLabel",
    "LinkLabel": "BodyAccentLabel", "OutlinedLabel": "OutlinedBodyLabel", "OutlinedNoteLabel": "OutlinedBodyAccentLabel",
}


def _role_arg(m: re.Match) -> str:
    role, tone = LABEL_ROLES[m.group(2)]
    return f'{m.group(1)}&"{role}"' + (f', &"{tone}"' if tone != "neutral" else "") + m.group(3)


def _spacing(m: re.Match) -> str:
    target = m.group(2)[:-1] if m.group(2) else "self"
    return f'{m.group(1)}B.spacing({target}, &"{GAP_STEPS[m.group(3)]}")'


# Button variations (before M26-B) as a look and tone.
BUTTON_LOOKS = {
    "Button": ("filled", "neutral"), "": ("filled", "neutral"), "AccentButton": ("filled", "accent"),
    "DangerButton": ("tonal", "danger"), "OutlineButton": ("outline", "neutral"),
    "OutlineDangerButton": ("outline", "danger"), "FlatButton": ("plain", "neutral"),
    "FlatDangerButton": ("plain", "danger"), "TextButton": ("plain", "accent"),
    "ChipButton": ("chip", "neutral"), "RoundChipButton": ("round_chip", "neutral"), "DashedButton": ("dashed", "neutral"),
}


def _split_args(text: str, start: int) -> tuple[list[str], int] | None:
    """The top-level arguments of the call whose "(" is at `start`, and the
    index after its ")"; None if the call doesn't close."""
    depth, args, cur, i, quote = 0, [], "", start + 1, ""
    while i < len(text):
        c = text[i]
        if quote:
            cur += c
            if c == "\\":
                cur += text[i + 1]
                i += 1
            elif c == quote:
                quote = ""
        elif c in "\"'":
            quote = c
            cur += c
        elif c in "([{":
            depth += 1
            cur += c
        elif c in ")]}":
            if depth == 0:
                args.append(cur)
                return [a for a in args if a.strip() != "" or len(args) > 1], i + 1
            depth -= 1
            cur += c
        elif c == "," and depth == 0:
            args.append(cur)
            cur = ""
        else:
            cur += c
        i += 1
    return None


def rewrite_b_button(text: str) -> tuple[str, int]:
    """B.button(text, &"AccentButton", action, tip) -> B.button(text, &"filled", action, &"accent", tip)."""
    out, n, pos = [], 0, 0
    key = "B.button("
    while True:
        i = text.find(key, pos)
        if i < 0:
            out.append(text[pos:])
            break
        parsed = _split_args(text, i + len(key) - 1)
        out.append(text[pos:i])
        if not parsed:
            out.append(key)
            pos = i + len(key)
            continue
        args, end = parsed
        m = re.fullmatch(r'(\s*)&"(\w*)"(\s*)', args[1]) if len(args) > 1 else None
        if not m or m.group(2) not in BUTTON_LOOKS:
            out.append(text[i:end])
            pos = end
            continue
        look, tone = BUTTON_LOOKS[m.group(2)]
        new = [args[0], f'{m.group(1)}&"{look}"']
        action = args[2] if len(args) > 2 else None
        tip = args[3] if len(args) > 3 else None
        if action is not None or tone != "neutral" or tip is not None:
            new.append(action if action is not None else " Callable()")
        if tone != "neutral" or tip is not None:
            new.append(f' &"{tone}"')
        if tip is not None:
            new.append(tip)
        out.append(key + ",".join(new) + ")")
        n += 1
        pos = end
    return "".join(out), n


def _set_look(m: re.Match) -> str:
    look, tone = BUTTON_LOOKS[m.group(3)]
    return f'{m.group(1)}{m.group(2)}set_look(&"{look}"' + (f', &"{tone}"' if tone != "neutral" else "") + ")"


RULES: dict[str, list[tuple[str, object]]] = {
    # M26.1/M26.2: one spacing scale.
    "steps": [
        (r'B\.pad\(&"Pad(\d+)"', lambda m: f'B.pad(&"{PAD_STEPS[m.group(1)]}"'),
        (r'^(\s*)([\w.]+\.)?theme_type_variation = &"Pad(\d+)"\s*$',
         lambda m: f'{m.group(1)}B.spacing({m.group(2)[:-1] if m.group(2) else "self"}, &"{PAD_STEPS[m.group(3)]}")'),
        (r'^(\s*)([\w.]+\.)?theme_type_variation = &"(' + _GAP + r')(?:VBox|HBox|HFlow)"\s*$', _spacing),
        (r'\bB\.(vbox|hbox|flow|wrap_row)\(&"(' + _GAP + r')"', lambda m: f'B.{m.group(1)}(&"{GAP_STEPS[m.group(2)]}"'),
        (r'&"xxl"', '&"2xl"'), (r'&"p32"', '&"3xl"'), (r'&"p40"', '&"4xl"'),
    ],
    # M26.3: six radii.
    "radii": [
        (r"\bRADIUS_(TRACK|BAR)\b", "RADIUS_XS"), (r"\bRADIUS_FLAT\b", "RADIUS_SM"),
        (r"\bRADIUS_SHEET\b", "RADIUS_XL"), (r"\bRADIUS_(FIELD_SM|TOAST|PILL)\b", "RADIUS_FULL"),
    ],
    # M26.5: text roles instead of label variations.
    "text": [
        (r'(Text\.(?:wrapped|line)\(.*?, )&"(' + "|".join(LABEL_ROLES) + r')"(\))', _role_arg),
        *[(rf'&"{old}"', f'&"{new}"') for old, new in LABEL_RENAMES.items()],
    ],
    # M26.7: buttons by look and tone.
    "buttons": [
        ("B.button(", rewrite_b_button),
        (r'^(\s*)([\w.]+\.)style = &"(' + "|".join(k for k in BUTTON_LOOKS if k) + r')"\s*$', _set_look),
    ],
    # M26.4: tones instead of kinds and styles.
    "tones": [
        (r"\bDialog\.Style\.NORMAL\b", '&"neutral"'), (r"\bDialog\.Style\.ACCENT\b", '&"accent"'),
        (r"\bDialog\.Style\.DANGER\b", '&"danger"'),
        (r"\bBanner\.Kind\.INFO\b", '&"accent"'), (r"\bBanner\.Kind\.WARNING\b", '&"warn"'),
        (r"\bBanner\.Kind\.ERROR\b", '&"danger"'), (r"\bBanner\.Kind\.SUCCESS\b", '&"good"'),
    ],
}


def scripts() -> list[Path]:
    return sorted(p for p in CLIENT.rglob("*.gd") if not SKIP & set(p.relative_to(CLIENT).parts)
                  and p.relative_to(CLIENT).as_posix() not in SKIP_FILES)


def apply(text: str, rules: list[tuple[str, object]]) -> tuple[str, int]:
    n = 0
    for pattern, repl in rules:
        if pattern == "B.button(":
            text, k = repl(text)
        else:
            text, k = re.subn(pattern, repl, text, flags=re.MULTILINE)
        n += k
    return text, n


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("sets", nargs="+", choices=sorted(RULES), help="rule sets to run, in order")
    ap.add_argument("--check", action="store_true", help="change nothing; exit 1 if a rule would")
    args = ap.parse_args()
    rules = [r for s in args.sets for r in RULES[s]]
    total = 0
    for path in scripts():
        old = path.read_text(encoding="utf-8")
        new, n = apply(old, rules)
        if n:
            total += n
            print(f"{path.relative_to(ROOT).as_posix()}: {n}")
            if not args.check:
                path.write_text(new, encoding="utf-8")
    print(f"ui_codemod: {total} change(s){' needed' if args.check else ''}")
    return 1 if args.check and total else 0


if __name__ == "__main__":
    sys.exit(main())
