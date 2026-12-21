"""Tests for tools/contractgen.py (run by `python tools/build.py test py`)."""

import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
_spec = importlib.util.spec_from_file_location("contractgen", ROOT / "tools" / "contractgen.py")
contractgen = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(contractgen)

GOOD = {
    "format": "webspace-contract/1",
    "limits": {"Doors": {
        "MaxDoors": {"value": 4, "about": "doors of a space", "schema": ["door#/properties/{front,back}/maxItems"]},
        "MaxDoorBytes": {"value": "2 KiB", "cpp": "std::size_t"},
        "MaxDoorSpeed": {"value": 2.0, "schema": [
            {"at": "door#/properties/speed/anyOf/1/range", "as": "[0, {}]"}]},
    }},
    "patterns": {"Names": {"DoorName": {"value": r"[a-z]\d*", "schema": ["door#/properties/name/pattern"]}}},
    "words": {"Doors": {"DoorKinds": {"value": ["slide", "swing"], "schema": ["door#/properties/kind/enum"]}}},
}
SCHEMA = {"properties": {
    "front": {"maxItems": 1}, "back": {"maxItems": 1}, "speed": {"anyOf": [{}, {"range": []}]},
    "name": {"pattern": ""}, "kind": {"enum": [], "title": "Kind"},
}}


class ContractTest(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        (self.root / "proto").mkdir()
        (self.root / "docs" / "schemas").mkdir(parents=True)
        (self.root / "docs" / "schemas" / "door.schema.json").write_text(json.dumps(SCHEMA), encoding="utf-8")

    def files(self, doc: dict | str = GOOD) -> dict[str, str]:
        text = doc if isinstance(doc, str) else json.dumps(doc)
        (self.root / "proto" / "contract.json").write_text(text, encoding="utf-8")
        return {p.as_posix(): t for p, t in contractgen.files(self.root).items()}

    def test_every_language_gets_every_entry(self) -> None:
        out = self.files()
        for path, lines in {
            contractgen.GO: ["\tMaxDoors = 4 // doors of a space", "\tMaxDoorBytes = 2048", "\tMaxDoorSpeed = 2.0",
                             "\tDoorName = `[a-z]\\d*`", '\tDoorKinds = []string{"slide", "swing"}'],
            contractgen.CPP: ["inline constexpr int kMaxDoors = 4;  // doors of a space",
                              "inline constexpr std::size_t kMaxDoorBytes = 2048;",
                              "inline constexpr double kMaxDoorSpeed = 2.0;",
                              'inline constexpr const char* kDoorName = "[a-z]\\\\d*";',
                              'inline constexpr const char* kDoorKinds[] = {"slide", "swing"};'],
            contractgen.GD: ["const MAX_DOORS := 4", "const MAX_DOOR_BYTES := 2048", "const MAX_DOOR_SPEED := 2.0",
                             'const DOOR_NAME := "[a-z]\\\\d*"', 'const DOOR_KINDS := ["slide", "swing"]'],
            contractgen.PY: ["MAX_DOORS = 4  # doors of a space", "MAX_DOOR_BYTES = 2048", "MAX_DOOR_SPEED = 2.0",
                             'DOOR_NAME = r"[a-z]\\d*"', 'DOOR_KINDS = ["slide", "swing"]'],
        }.items():
            have = out[path.as_posix()].splitlines()
            for line in lines:
                self.assertIn(line, have, path)

    def test_the_schemas_are_filled(self) -> None:
        props = json.loads(self.files()["docs/schemas/door.schema.json"])["properties"]
        self.assertEqual([props["front"]["maxItems"], props["back"]["maxItems"]], [4, 4])
        self.assertEqual(props["speed"]["anyOf"][1]["range"], [0, 2.0])
        self.assertEqual(props["name"]["pattern"], r"^[a-z]\d*$")
        self.assertEqual(props["kind"], {"enum": ["slide", "swing"], "title": "Kind"})

    def test_mistakes_are_named(self) -> None:
        def with_limit(name: str, entry: dict) -> dict:
            return {**GOOD, "limits": {"Doors": {name: entry}}}

        for doc, message in [
            ({**GOOD, "format": "x"}, "must have"),
            (with_limit("maxDoors", {"value": 1}), "names look like"),
            (with_limit("MaxDoors", {"value": 1, "abuot": ""}), "takes value"),
            (with_limit("MaxDoors", {"about": "none"}), "takes value"),
            (with_limit("MaxDoors", {"value": "2 KB"}), "not a number or a size"),
            (with_limit("MaxDoors", {"value": True}), "not a number"),
            (with_limit("DoorKinds", {"value": 1}), "listed twice"),
            (with_limit("MaxDoors", {"value": 1, "schema": ["door#/properties/side/maxItems"]}), "there is no"),
            (with_limit("MaxDoors", {"value": 1, "schema": ["gate#/maxItems"]}), "there is no"),
            ({**GOOD, "words": {"Doors": {"DoorKinds": {"value": ["a", "a"]}}}}, "each once"),
            ('{"format": "webspace-contract/1", "format": "webspace-contract/1"}', "listed twice"),
        ]:
            with self.subTest(message=message, doc=doc), self.assertRaisesRegex(contractgen.ContractError, message):
                self.files(doc)

    def test_names(self) -> None:
        for name, want in {"MaxPaneVAligns": "MAX_PANE_V_ALIGNS", "MaxSets": "MAX_SETS"}.items():
            self.assertEqual(contractgen.upper(name), want)


if __name__ == "__main__":
    unittest.main()
