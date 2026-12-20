"""Pieces (0.4.0 M22-C): the library, expansion and the source format.
Run: python tools/build.py test py"""

from __future__ import annotations

import copy
import json
import tempfile
import unittest
from pathlib import Path

import pieces
import voxspace
from pieces import PieceError, example_doc, expand, load_library


def _source(folder: Path, doc: dict) -> None:
    from voxel import Palette, VoxelGrid
    pal = Palette()
    pal.add("grass", "#5c9a48")
    g = VoxelGrid([-16.0, -0.5, -16.0], [16.0, 0.0, 16.0], 0.5, pal)
    g.v[:, :, :] = 1
    (folder / "voxels").mkdir(parents=True, exist_ok=True)
    (folder / "voxels" / "ground.vox").write_bytes(voxspace.grid_to_vox(g, (0, 0, 0)))
    voxspace.save(folder, doc)


class LibraryTest(unittest.TestCase):
    def test_every_template_loads_and_expands(self) -> None:
        lib = load_library()
        self.assertEqual(len(lib.templates), 19)
        for kind in lib.templates:
            exp = expand(example_doc(kind, lib), None, lib)
            voxspace.check(exp.doc)  # what a piece makes meets the source's own rules
            self.assertNotIn("pieces", exp.doc)

    def test_goldens_and_server_copy_are_current(self) -> None:
        self.assertEqual(pieces.main(["--check"]), 0, "run python tools/build.py pieces")

    def test_schema_lists_match_the_kit(self) -> None:
        # docs/schemas/piece.schema.json is for authors' editors; the kit is
        # the truth, so the schema's lists must follow it.
        root = Path(__file__).resolve().parents[3]
        schema = json.loads((root / "docs" / "schemas" / "piece.schema.json").read_text())
        props = schema["properties"]
        param = schema["$defs"]["param"]["properties"]
        self.assertEqual(props["format"]["const"], pieces.FORMAT)
        self.assertEqual(sorted(props), sorted(pieces.TEMPLATE_KEYS))
        self.assertEqual(props["category"]["enum"], list(pieces.CATEGORIES))
        self.assertEqual(sorted(param), sorted(pieces.PARAM_KEYS))
        self.assertEqual(param["type"]["enum"], list(pieces.PARAM_TYPES))
        self.assertEqual(sorted(props["build"]["properties"]), sorted(pieces.BUILD_KEYS))

    def test_every_piece_with_rules_has_a_logic_test(self) -> None:
        lib = load_library()
        tests = {p.stem for p in (pieces.LIBRARY / "tests").glob("*.json")}
        for kind in lib.templates:
            if expand(example_doc(kind, lib), None, lib).files.get("logic/pieces.json"):
                self.assertIn(kind, tests, f"piece_library/tests/{kind}.json is missing")

    def test_min_app_comes_from_the_pieces(self) -> None:
        doc = example_doc("build_bench")
        self.assertEqual(expand(doc).doc["logic"]["min_app"], "0.4.0")
        doc = example_doc("sign_board")
        self.assertNotIn("min_app", expand(doc).doc.get("logic", {}))
        doc = example_doc("coin_hunt")
        doc["logic"] = {"min_app": "0.3.1"}
        self.assertEqual(expand(doc).doc["logic"]["min_app"], "0.3.1")  # never lowered


class ExpandTest(unittest.TestCase):
    def refuses(self, doc: dict, words: str, folder: Path | None = None) -> None:
        with self.assertRaises(PieceError) as e:
            expand(doc, folder)
        self.assertIn(words, str(e.exception))

    def test_refusals(self) -> None:
        base = example_doc("button")
        doc = copy.deepcopy(base)
        doc["pieces"][0]["kind"] = "rocket"
        self.refuses(doc, "not in the piece library")
        doc = example_doc("spawn")
        doc["pieces"].append(copy.deepcopy(doc["pieces"][0]))
        self.refuses(doc, "used twice")
        doc = copy.deepcopy(base)
        doc["pieces"][0]["name"] = "a_very_long_piece_name"
        self.refuses(doc, "at most 16 long")
        doc = copy.deepcopy(base)
        doc["pieces"][0]["settings"]["colour"] = "red"
        self.refuses(doc, "settings.colour is a colour")
        doc = copy.deepcopy(base)
        doc["pieces"][0]["settings"]["volume"] = 1
        self.refuses(doc, "has no setting 'volume'")
        doc = copy.deepcopy(base)
        doc["pieces"][0]["settings"]["press"] = [{"do": "open_door", "door": "bell"}]
        self.refuses(doc, "a button can't open")
        doc = copy.deepcopy(base)
        doc["pieces"][0]["settings"]["timer_ends"] = [{"do": "teleport", "spawn": "start"}]
        self.refuses(doc, "needs a visitor")
        doc = copy.deepcopy(base)
        doc["pieces"][0]["settings"]["press"] = [{"do": "toast", "text": "x"}] * 7
        self.refuses(doc, "at most 6 steps")
        doc = example_doc("teleport_pad")
        doc["pieces"][0]["settings"]["to"] = "nowhere"
        self.refuses(doc, "no spawn point 'nowhere'")
        doc = example_doc("build_bench")
        doc["pieces"][0]["yaw"] = 45
        self.refuses(doc, "quarter turns")
        doc = example_doc("block_letters")
        doc["pieces"][0]["settings"]["text"] = "HI!"
        self.refuses(doc, "not '!'")

    def test_rules_json_must_include_the_pieces(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / "logic").mkdir()
            (folder / "logic" / "rules.json").write_text('{"format": "webspace-rules/1"}', encoding="utf-8")
            self.refuses(example_doc("button"), 'must list "pieces.json" in include', folder)
            (folder / "logic" / "rules.json").write_text(
                '{"format": "webspace-rules/1", "include": ["pieces.json"]}', encoding="utf-8")
            files = expand(example_doc("button"), folder).files
            self.assertNotIn("logic/rules.json", files)
            self.assertIn("logic/pieces.json", files)
        files = expand(example_doc("button")).files
        self.assertEqual(json.loads(files["logic/rules.json"]),
                         {"format": "webspace-rules/1", "include": ["pieces.json"]})

    def test_names_are_prefixed_so_two_hunts_never_collide(self) -> None:
        doc = example_doc("coin_hunt")
        second = copy.deepcopy(doc["pieces"][0])
        second["name"] = "hunt2"
        doc["pieces"].append(second)
        exp = expand(doc)
        self.assertEqual([s["name"] for s in exp.doc["sets"]], ["hunt", "hunt2"])
        rules = json.loads(exp.files["logic/pieces.json"])
        self.assertEqual(set(rules["player_vars"]), {"hunt_score", "hunt2_score"})
        self.assertEqual(len(exp.doc["logic"]["hud"]), 2)

    def test_offsets_turn_with_the_piece(self) -> None:
        doc = example_doc("button")
        doc["pieces"] = doc["pieces"][1:]  # the door alone
        doc["pieces"][0]["yaw"] = 90
        exp = expand(doc)
        door = doc["pieces"][0]
        col = exp.doc["colliders"][0]
        self.assertEqual(col["box"]["center"], [float(door["position"][0]), 1.25, float(door["position"][2])])
        self.assertEqual(col["yaw"], 90.0)

    def test_steps_bring_their_files(self) -> None:
        exp = expand(example_doc("button"))
        self.assertIn("sounds/pieces/chime.wav", exp.files)
        self.assertEqual(exp.doc["logic"]["sounds"]["piece_chime"]["file"], "sounds/pieces/chime.wav")
        self.assertTrue(exp.files["sounds/pieces/chime.wav"].startswith(b"RIFF"))


class SourceTest(unittest.TestCase):
    def test_round_trip_keeps_pieces_editor_and_stamps(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            doc = example_doc("button")
            doc["editor"] = {"grid": 0.5}
            _source(folder, doc)
            text = (folder / "voxspace.json").read_text(encoding="utf-8")
            voxspace.save(folder, voxspace.load(folder))
            self.assertEqual((folder / "voxspace.json").read_text(encoding="utf-8"), text)

    def test_older_versions_have_no_pieces(self) -> None:
        doc = example_doc("spawn")
        doc["version"] = 8
        with self.assertRaises(voxspace.VoxSpaceError):
            voxspace.check(doc)

    def test_build_writes_the_pieces_files(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "quiz"
            folder.mkdir()
            _source(folder, example_doc("quiz_board"))
            self.assertEqual(voxspace.build(folder), 0)
            for rel in ("logic/pieces.json", "logic/rules.json", "logic/quiz_questions.json", "panes/pieces/quiz.json",
                        "sounds/pieces/chime.wav", "logic.json", "scene.glb"):
                self.assertTrue((folder / rel).exists(), rel)
            self.assertFalse((folder / "pieces").exists())  # generated models are never written
            logic = json.loads((folder / "logic.json").read_text(encoding="utf-8"))
            self.assertEqual(logic["min_app"], "0.3.0")


if __name__ == "__main__":
    unittest.main()
