"""proto/contract.json: every limit, word list and text pattern that more
than one part of the project knows. This writes them for each language and
into the JSON schemas (`python tools/build.py proto`), so a value is typed
once:

    server/internal/contract/contract.go        contract.MaxSets
    proto/cpp/include/webspace/proto/contract_generated.h   contract::kMaxSets
    client/runtime/contract.gd                  Contract.MAX_SETS
    tools/gltfgen/contract.py                   contract.MAX_SETS
    docs/schemas/*.schema.json                  the values at an entry's "schema"

An entry is {"value": ..., "about": "what it counts", "cpp": a C++ type,
"schema": where it stands in the schemas}. A value may be a size ("256 KiB").
A schema place is "FILE#/path/to/maxItems"; {a,b} stands for each of them,
and {"at": place, "as": "text with {}"} writes the value inside a longer one.
"""

from __future__ import annotations

import itertools
import json
import re
from pathlib import Path

FORMAT = "webspace-contract/1"
SOURCE = Path("proto") / "contract.json"
GO = Path("server/internal/contract/contract.go")
CPP = Path("proto/cpp/include/webspace/proto/contract_generated.h")
GD = Path("client/runtime/contract.gd")
PY = Path("tools/gltfgen/contract.py")
SCHEMAS = Path("docs/schemas")
SIZES = {"KiB": 1 << 10, "MiB": 1 << 20}
KINDS = ("limits", "words", "patterns")
FIELDS = {"value", "about", "cpp", "schema"}
MADE = "Made from proto/contract.json by `python tools/build.py proto`. Do not edit."


class ContractError(ValueError):
    """The contract file is wrong; the text says what to fix."""


def load(root: Path) -> dict:
    """The contract as {kind: {section: {name: entry}}}, checked, with sizes
    as numbers."""
    def pairs(items: list) -> dict:
        out = dict(items)
        if len(out) != len(items):
            raise ContractError(f"a name is listed twice among {', '.join(k for k, _ in items)}")
        return out

    doc = json.loads((root / SOURCE).read_text(encoding="utf-8"), object_pairs_hook=pairs)
    if doc.get("format") != FORMAT:
        raise ContractError(f"{SOURCE} must have \"format\": \"{FORMAT}\"")
    seen: set[str] = set()
    out: dict = {}
    for kind in KINDS:
        out[kind] = {}
        for section, entries in doc[kind].items():
            out[kind][section] = {name: _entry(kind, name, dict(e)) for name, e in entries.items()}
            for name in entries:
                if name in seen:
                    raise ContractError(f"{name} is listed twice")
                seen.add(name)
    return out


def _entry(kind: str, name: str, entry: dict) -> dict:
    if not re.fullmatch(r"[A-Z][A-Za-z0-9]+", name):
        raise ContractError(f"{name}: names look like MaxSets")
    if set(entry) - FIELDS or "value" not in entry:
        raise ContractError(f"{name} takes value, about, cpp and schema")
    value = entry["value"]
    if kind == "limits" and isinstance(value, str):
        number, _, unit = value.partition(" ")
        if unit not in SIZES or not number.isdigit():
            raise ContractError(f"{name}: {value!r} is not a number or a size like \"256 KiB\"")
        entry["value"] = int(number) * SIZES[unit]
    elif kind == "limits":
        ok = isinstance(value, (int, float)) and not isinstance(value, bool)
        if not ok:
            raise ContractError(f"{name}: {value!r} is not a number")
    elif kind == "words":
        if not value or not all(isinstance(w, str) for w in value) or len(set(value)) != len(value):
            raise ContractError(f"{name} lists words, each once")
    elif not isinstance(value, str):
        raise ContractError(f"{name} is a regular expression without ^ and $")
    return entry


def upper(name: str) -> str:
    """MaxPaneVAligns -> MAX_PANE_V_ALIGNS, for GDScript and Python."""
    return re.sub(r"(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])", "_", name).upper()


def _quoted(text: str) -> str:
    return json.dumps(text, ensure_ascii=False)


def _wrap(head: str, items: list[str], tail: str, indent: str, width: int = 110) -> list[str]:
    """`head` + the items + `tail`, on one line or on several."""
    one = head + ", ".join(items) + tail
    if len(one) <= width:
        return [one]
    out, line = [head], indent
    for item in items:
        if len(line) + len(item) + 1 > width:
            out.append(line.rstrip())
            line = indent
        line += item + ", "
    return [*out, line.rstrip(), tail]


def _comment(entry: dict, mark: str) -> str:
    return f"{mark}{entry['about']}" if entry.get("about") else ""


def go(contract: dict) -> str:
    out = [f"// Code generated from {SOURCE.as_posix()} by build.py proto. DO NOT EDIT.", "",
           "// Package contract holds the limits, word lists and text patterns the server",
           "// shares with the app, the tools and the JSON schemas.",
           "package contract"]
    for kind, write in (("limits", repr), ("patterns", lambda v: f"`{v}`")):
        for section, entries in contract[kind].items():
            out += ["", f"// {section}.", "const ("]
            out += [f"\t{name} = {write(e['value'])}{_comment(e, ' // ')}" for name, e in entries.items()]
            out += [")"]
    for section, entries in contract["words"].items():
        out += ["", f"// {section}.", "var ("]
        for name, e in entries.items():
            out += [_comment(e, f"\t// {name}: ")] if e.get("about") else []
            out += _wrap(f"\t{name} = []string{{", [_quoted(w) for w in e["value"]], "}", "\t\t")
        out += [")"]
    return "\n".join(out) + "\n"


def cpp(contract: dict) -> str:
    out = [f"// {MADE}", "#pragma once", "", "#include <cstddef>", "#include <cstdint>", "",
           "namespace webspace::contract {"]
    for section, entries in contract["limits"].items():
        out += ["", f"// {section}."]
        for name, e in entries.items():
            type_ = e.get("cpp", "double" if isinstance(e["value"], float) else "int")
            out.append(f"inline constexpr {type_} k{name} = {e['value']!r};{_comment(e, '  // ')}")
    for section, entries in contract["patterns"].items():
        out += ["", f"// {section}."]
        out += [f"inline constexpr const char* k{name} = {_quoted(e['value'])};{_comment(e, '  // ')}"
                for name, e in entries.items()]
    for section, entries in contract["words"].items():
        out += ["", f"// {section}."]
        for name, e in entries.items():
            out += [_comment(e, "// ")] if e.get("about") else []
            out += _wrap(f"inline constexpr const char* k{name}[] = {{", [_quoted(w) for w in e["value"]], "};", "    ")
    return "\n".join([*out, "", "}  // namespace webspace::contract"]) + "\n"


def gd(contract: dict) -> str:
    out = ["class_name Contract", "extends RefCounted",
           "## The limits, word lists and text patterns the app shares with the server,",
           "## the core, the tools and the JSON schemas.",
           f"## {MADE}"]
    for kind in ("limits", "patterns"):
        for section, entries in contract[kind].items():
            out += ["", f"# {section}."]
            for name, e in entries.items():
                out += [_comment(e, "## ")] if e.get("about") else []
                out += [f"const {upper(name)} := {_quoted(e['value']) if kind == 'patterns' else repr(e['value'])}"]
    for section, entries in contract["words"].items():
        out += ["", f"# {section}."]
        for name, e in entries.items():
            out += [_comment(e, "## ")] if e.get("about") else []
            out += _wrap(f"const {upper(name)} := [", [_quoted(w) for w in e["value"]], "]", "\t")
    return "\n".join(out) + "\n"


def py(contract: dict) -> str:
    out = ['"""The limits, word lists and text patterns the voxel kit shares with the',
           "server, the app and the JSON schemas.", f'{MADE}"""']
    for kind in KINDS:
        for section, entries in contract[kind].items():
            out += ["", f"# {section}."]
            for name, e in entries.items():
                if kind == "words":
                    out += [_comment(e, "# ")] if e.get("about") else []
                    out += _wrap(f"{upper(name)} = [", [_quoted(w) for w in e["value"]], "]", "    ")
                else:
                    value = f"r{_quoted(e['value']).replace(chr(92) * 2, chr(92))}" if kind == "patterns" else repr(e["value"])
                    out += [f"{upper(name)} = {value}{_comment(e, '  # ')}"]
    return "\n".join(out) + "\n"


# --- the schemas ------------------------------------------------------------


def places(place: str) -> list[str]:
    """A schema place with every {a,b} written out."""
    parts = re.split(r"\{([^{}]*)\}", place)
    choices = [p.split(",") if i % 2 else [p] for i, p in enumerate(parts)]
    return ["".join(c) for c in itertools.product(*choices)]


def fill_schemas(contract: dict, schemas: dict[str, dict]) -> None:
    """Writes every entry's value at its places in the schemas ({"logic": the
    parsed file, ...})."""
    for kind in KINDS:
        for entries in contract[kind].values():
            for name, e in entries.items():
                for place in e.get("schema", []):
                    at, as_ = (place["at"], place["as"]) if isinstance(place, dict) else (place, None)
                    for one in places(at):
                        _fill(schemas, name, one, _written(kind, e["value"], as_))


def _written(kind: str, value: object, as_: str | None) -> object:
    if isinstance(value, float) and value.is_integer():
        value = int(value)
    if as_ is None:
        return f"^{value}$" if kind == "patterns" else value
    text = as_.replace("{}", str(value))
    return text if kind == "patterns" else json.loads(text)


def _fill(schemas: dict[str, dict], name: str, place: str, value: object) -> None:
    file, _, path = place.partition("#/")
    node: object = schemas.get(file)
    *way, last = path.split("/")
    for step in way:
        node = node[int(step)] if isinstance(node, list) else node.get(step) if isinstance(node, dict) else None
        if node is None:
            break
    if not isinstance(node, dict) or last not in node:
        raise ContractError(f"{name}: there is no {place} in {SCHEMAS.as_posix()}")
    node[last] = value


# --- all of it --------------------------------------------------------------


def files(root: Path) -> dict[Path, str]:
    """What the contract makes, by path from the repository's root. The Go
    file still needs gofmt."""
    contract = load(root)
    out = {GO: go(contract), CPP: cpp(contract), GD: gd(contract), PY: py(contract)}
    paths = {p.name.removesuffix(".schema.json"): p for p in sorted((root / SCHEMAS).glob("*.schema.json"))}
    schemas = {name: json.loads(p.read_text(encoding="utf-8")) for name, p in paths.items()}
    fill_schemas(contract, schemas)
    for name, p in paths.items():
        out[SCHEMAS / p.name] = json.dumps(schemas[name], indent=2, ensure_ascii=False) + "\n"
    return out
