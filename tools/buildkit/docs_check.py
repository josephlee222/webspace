"""Checks that keep the docs from drifting (`python tools/build.py docs`).

Standard library only. `build.py` passes in what only it knows (its command
names and its pinned tool versions); everything else is read from the
repository:

- every relative link in a Markdown file resolves, and so does its `#anchor`;
- every page in docs/ is on the docs index (docs/README.md), and so is
  docs/releases/;
- every page in docs/ follows the page template (docs/README.md, "Writing a
  page"): a title, a purpose line, a "**For:**" line, sections, and
  "## See also" last;
- every `build.py <command>` a doc names is a real command;
- VERSIONS.md names every pinned version the build files set;
- no comment or doc names a build plan's task ("M7.4"): the plans are not in
  the repository, so the code says what it does and why instead.
"""

from __future__ import annotations

import json
import re
import subprocess
from pathlib import Path

SKIP_DIRS = {".git", "build", "export", "dist", "node_modules", "addons", ".godot", "_deps"}
LINK = re.compile(r"(?<!!)\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)|!\[[^\]]*\]\(([^)\s]+)\)")
FENCE = re.compile(r"^\s*(```|~~~)")
COMMAND = re.compile(r"build\.py\s+([a-z][a-z-]*)")
FOR_LINE = re.compile(r"^\*\*For:\*\* \S")
# A plan's task or bundle: M7.4, M23-B, "v0.3 M16", "Gate M4", "0.4.0 R.12".
PLAN_CODE = re.compile(r"(?<![\w./-])(?:M\d{1,2}(?:\.\d{1,2}(?![\w.]| \d)|-[A-Z]\b)|(?:v?0\.\d(?:\.\d)?|Gate|plan) (?:M\d{1,2}|R\.\d+)\b)")
CODE_SUFFIXES = {".gd", ".gdshader", ".gdshaderinc", ".go", ".py", ".cpp", ".hpp", ".fbs", ".md", ".sh", ".toml", ".yml"}
# Release notes are history, and CLAUDE.md says how a bundle's PR is named.
PLAN_CODE_FREE = ("docs/releases/", "CLAUDE.md", "tools/tests/test_docs_check.py", "tools/buildkit/docs_check.py")


def markdown_files(root: Path) -> list[Path]:
    root = root.resolve()  # Windows: temp paths can be 8.3 short names until resolved
    out = []
    for p in sorted(root.rglob("*.md")):
        rel = p.relative_to(root).parts
        if any(part in SKIP_DIRS or part.startswith(".") for part in rel[:-1]):
            continue
        out.append(p)
    return out


def _prose(text: str) -> list[tuple[int, str]]:
    """Lines outside fenced code blocks, numbered from 1."""
    out, fenced = [], False
    for i, line in enumerate(text.splitlines(), 1):
        if FENCE.match(line):
            fenced = not fenced
            continue
        if not fenced:
            out.append((i, line))
    return out


def slug(heading: str) -> str:
    """GitHub's anchor for a heading: lower case, punctuation dropped, spaces to hyphens."""
    s = re.sub(r"[^\w\- ]", "", heading.strip().lower())
    return s.replace(" ", "-")


def anchors(path: Path, cache: dict[Path, set[str]]) -> set[str]:
    if path not in cache:
        seen: dict[str, int] = {}
        out = set()
        for _, line in _prose(path.read_text(encoding="utf-8")):
            m = re.match(r"^#{1,6}\s+(.*?)\s*#*\s*$", line)
            if not m:
                continue
            base = slug(m.group(1))
            n = seen.get(base, 0)
            seen[base] = n + 1
            out.add(base if n == 0 else f"{base}-{n}")
        cache[path] = out
    return cache[path]


def check_links(root: Path, files: list[Path]) -> list[str]:
    root = root.resolve()  # Windows: temp paths can be 8.3 short names until resolved
    problems, cache = [], {}
    for f in files:
        for n, line in _prose(f.read_text(encoding="utf-8")):
            line = re.sub(r"`[^`]*`", "", line)  # code spans are not links
            for m in LINK.finditer(line):
                target = m.group(1) or m.group(2)
                if re.match(r"^[a-z][a-z0-9+.-]*:", target):  # https:, mailto:, webspace:
                    continue
                path_part, _, anchor = target.partition("#")
                dest = f if not path_part else (f.parent / path_part).resolve()
                where = f"{f.relative_to(root)}:{n}"
                if not dest.exists():
                    problems.append(f"{where}: link to a missing file: {target}")
                    continue
                if anchor and dest.suffix == ".md" and anchor not in anchors(dest, cache):
                    problems.append(f"{where}: no heading for #{anchor} in {dest.relative_to(root)}")
    return problems


def check_index(root: Path) -> list[str]:
    root = root.resolve()  # Windows: temp paths can be 8.3 short names until resolved
    docs = root / "docs"
    index = (docs / "README.md").read_text(encoding="utf-8")
    linked = {(docs / t.partition("#")[0]).resolve() for t in re.findall(r"\]\(([^)#\s]+)", index)}
    problems = []
    for p in sorted(docs.glob("*.md")):
        if p.name != "README.md" and p.resolve() not in linked:
            problems.append(f"docs/README.md: {p.name} is not on the index")
    if (docs / "releases").is_dir() and (docs / "releases").resolve() not in linked:
        problems.append("docs/README.md: releases/ is not on the index")
    return problems


def check_template(root: Path) -> list[str]:
    root = root.resolve()  # Windows: temp paths can be 8.3 short names until resolved
    problems = []
    for p in sorted((root / "docs").glob("*.md")):
        if p.name == "README.md":
            continue
        name = f"docs/{p.name}"
        lines = p.read_text(encoding="utf-8").splitlines()
        body = [l for l in lines if l.strip()]
        if not body or not body[0].startswith("# "):
            problems.append(f"{name}: the first line must be the title (# Title)")
            continue
        if re.search(r"\(M\d|\(v0\.\d|\bM\d+(\.\d+)?\)", body[0]):
            problems.append(f"{name}: the title carries a plan tag")
        if len(body) < 3 or body[1].startswith(("#", ">", "|", "-", "```", "**For:**")):
            problems.append(f"{name}: the title must be followed by a one-line purpose")
        if len(body) < 3 or not FOR_LINE.match(body[2]):
            problems.append(f"{name}: the purpose must be followed by '**For:** who reads it'")
        headings = [l for _, l in _prose("\n".join(lines)) if l.startswith("## ")]
        if not headings or headings[-1].strip() != "## See also":
            problems.append(f"{name}: the last section must be '## See also'")
    return problems


def check_commands(root: Path, files: list[Path], commands: set[str]) -> list[str]:
    root = root.resolve()  # Windows: temp paths can be 8.3 short names until resolved
    problems = []
    for f in files:
        for n, line in enumerate(f.read_text(encoding="utf-8").splitlines(), 1):
            for m in COMMAND.finditer(line):
                if m.group(1) not in commands:
                    problems.append(f"{f.relative_to(root)}:{n}: build.py has no command '{m.group(1)}'")
    return problems


def pins(root: Path, tool_pins: dict[str, str]) -> dict[str, str]:
    """Name -> version for everything a build file pins."""
    out = dict(tool_pins)
    for req in ["tools/requirements.txt", "tools/requirements-admin.txt", "tools/requirements-web.txt",
                "tools/gltfgen/requirements.txt"]:
        for line in (root / req).read_text(encoding="utf-8").splitlines():
            m = re.match(r"^([A-Za-z0-9_.-]+)==(\S+)", line.strip())
            if m:
                out[m.group(1)] = m.group(2)
    for mod in ["server/go.mod"]:
        text = (root / mod).read_text(encoding="utf-8")
        for name, ver in re.findall(r"^\s*(?:require\s+)?([a-z0-9.\-]+\.[a-z]+/[^\s]+)\s+(v[^\s]+?)(?:\+incompatible)?(?:\s*//.*)?$", text, re.M):
            if "josephlee222/webspace" in name:
                continue
            out[name] = ver
        m = re.search(r"^toolchain go(\S+)", text, re.M)
        if m:
            out["toolchain"] = "go" + m.group(1)
    for cm in ["client/native/CMakeLists.txt", "client/native/core/CMakeLists.txt"]:
        text = (root / cm).read_text(encoding="utf-8")
        for block in re.findall(r"FetchContent_Declare\((.*?)\)", text, re.S):
            name = block.split()[0]
            tag = re.search(r"GIT_TAG\s+(\S+)(?:\s*#\s*(\S+))?", block)
            if tag:
                out[name] = tag.group(2) or tag.group(1)
    pkg = json.loads((root / "tools/gltf-validate/package.json").read_text(encoding="utf-8"))
    out.update(pkg.get("dependencies", {}))
    m = re.search(r"ACTIONLINT_VERSION:\s*(\S+)", (root / ".github/workflows/ci.yml").read_text(encoding="utf-8"))
    if m:
        out["actionlint"] = m.group(1)
    m = re.search(r'EMSCRIPTEN_VERSION = "([^"]+)"', (root / "tools/buildkit/emscripten.py").read_text(encoding="utf-8"))
    if m:
        out["Emscripten"] = m.group(1)
    m = re.search(r'VERSION:\s*"([^"]+)"', (root / ".github/actions/setup-sccache/action.yml").read_text(encoding="utf-8"))
    if m:
        out["sccache"] = m.group(1)
    return out


def check_versions(root: Path, tool_pins: dict[str, str]) -> list[str]:
    rows = [l.lower() for l in (root / "VERSIONS.md").read_text(encoding="utf-8").splitlines() if l.startswith("|")]
    problems = []
    for name, ver in sorted(pins(root, tool_pins).items()):
        short = name.lower().rsplit("/", 1)[-1] if "/" in name and not name.startswith("golang.org") else name.lower()
        names = {name.lower(), short}
        v = ver.lower().lstrip("v")
        if not any(any(n in r for n in names) and v in r for r in rows):
            problems.append(f"VERSIONS.md: no row names {name} {ver}")
    return problems


def tracked_files(root: Path) -> list[Path]:
    listed = subprocess.run(["git", "ls-files", "-z"], cwd=root, capture_output=True, text=True, check=True).stdout
    return [root / f for f in listed.split("\0") if f and Path(f).suffix in CODE_SUFFIXES]


def check_plan_codes(root: Path, files: list[Path]) -> list[str]:
    problems = []
    for f in files:
        rel = f.relative_to(root).as_posix()
        if rel.startswith(PLAN_CODE_FREE) or not f.is_file():
            continue
        for n, line in enumerate(f.read_text(encoding="utf-8").splitlines(), 1):
            m = PLAN_CODE.search(line)
            if m:
                problems.append(f"{rel}:{n}: names the plan's task '{m.group(0)}'; say what the code does instead")
    return problems


def check(root: Path, commands: set[str], tool_pins: dict[str, str]) -> list[str]:
    files = markdown_files(root)
    return (check_links(root, files) + check_index(root) + check_template(root)
            + check_commands(root, files, commands) + check_versions(root, tool_pins)
            + check_plan_codes(root, tracked_files(root)))
