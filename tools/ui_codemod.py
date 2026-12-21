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
