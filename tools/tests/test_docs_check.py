"""Tests for tools/buildkit/docs_check.py (run by `python tools/build.py test py`)."""

import tempfile
import unittest
from pathlib import Path

from buildkit import docs_check


GOOD_PAGE = """# Skies

What a sky can be.

**For:** space makers.

## Presets

See [the index](README.md) and [presets](#presets).

```
[not a link](missing.md)
```

## See also

- [README.md](README.md): the index
"""


class DocsCheckTest(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)
        (self.root / "docs" / "releases").mkdir(parents=True)
        (self.root / "docs" / "README.md").write_text("[sky](sky.md) [notes](releases/)\n", encoding="utf-8")
        (self.root / "docs" / "sky.md").write_text(GOOD_PAGE, encoding="utf-8")

    def tearDown(self):
        self._tmp.cleanup()

    def files(self):
        return docs_check.markdown_files(self.root)

    def test_a_good_page_passes(self):
        self.assertEqual(docs_check.check_links(self.root, self.files()), [])
        self.assertEqual(docs_check.check_index(self.root), [])
        self.assertEqual(docs_check.check_template(self.root), [])

    def test_plan_codes_are_found_and_look_alikes_are_not(self):
        page = self.root / "code.gd"
        for line in ["## Emotes (v0.3 M13.20): wave", "# M23-B: the rail", "# Gate M4", "// 0.4.0 R.12: kept"]:
            page.write_text(line + "\n", encoding="utf-8")
            self.assertEqual(len(docs_check.check_plan_codes(self.root, [page])), 1, line)
        for line in ["## the substation in F6", 'd="M12.5 3L4 5"', "# 0.4.0 apps read it", "var M2 := 1", "## -M1.5"]:
            page.write_text(line + "\n", encoding="utf-8")
            self.assertEqual(docs_check.check_plan_codes(self.root, [page]), [], line)

    def test_slug_matches_github(self):
        self.assertEqual(docs_check.slug("Sky (`client/runtime/sky/`)"), "sky-clientruntimesky")
        self.assertEqual(docs_check.slug("Spaces with logic need wsd 0.2"), "spaces-with-logic-need-wsd-02")

    def test_broken_links_and_anchors_are_found(self):
        page = self.root / "docs" / "sky.md"
        page.write_text(GOOD_PAGE + "[gone](gone.md) [bad](README.md#nowhere) [web](https://example.com)\n", encoding="utf-8")
        problems = docs_check.check_links(self.root, self.files())
        self.assertEqual(len(problems), 2, problems)
        self.assertIn("missing file: gone.md", problems[0])
        self.assertIn("#nowhere", problems[1])

    def test_unlisted_page_and_bad_shape(self):
        (self.root / "docs" / "water.md").write_text("# Water (M8)\n\n**For:** nobody\n\n## Waves\n", encoding="utf-8")
        self.assertEqual(docs_check.check_index(self.root), ["docs/README.md: water.md is not on the index"])
        problems = "\n".join(docs_check.check_template(self.root))
        self.assertIn("plan tag", problems)
        self.assertIn("one-line purpose", problems)
        self.assertIn("See also", problems)

    def test_unknown_build_command(self):
        (self.root / "docs" / "sky.md").write_text(GOOD_PAGE + "Run `python tools/build.py shots` and `build.py nope`.\n", encoding="utf-8")
        problems = docs_check.check_commands(self.root, self.files(), {"shots"})
        self.assertEqual(len(problems), 1)
        self.assertIn("'nope'", problems[0])

    def test_versions_must_name_every_pin(self):
        r = self.root
        for p, text in {
            "tools/requirements.txt": "gdtoolkit==4.8.0\n",
            "tools/requirements-admin.txt": "playwright==1.63.0\n",
            "tools/requirements-web.txt": "brotli==1.2.1\n",
            "tools/gltfgen/requirements.txt": "# kit\nnumpy==2.5.5\n",
            "server/go.mod": "module x\n\ntoolchain go1.27.5\n\nrequire (\n\tgithub.com/coder/websocket v1.8.16\n\tgithub.com/google/flatbuffers v26.12.11+incompatible\n)\n",
            "client/native/CMakeLists.txt": "FetchContent_Declare(\n    Catch2\n    GIT_TAG v3.16.1\n)\n",
            "client/native/core/CMakeLists.txt": "FetchContent_Declare(\n    yyjson\n    GIT_TAG 138b4a7 # 0.13.0\n)\n",
            "tools/gltf-validate/package.json": '{"dependencies": {"gltf-validator": "2.0.0-dev.3.10"}}',
            ".github/workflows/ci.yml": "env:\n  ACTIONLINT_VERSION: v1.7.12\n",
            ".github/actions/setup-sccache/action.yml": 'VERSION: "0.21.0"\n',
            "tools/buildkit/emscripten.py": 'EMSCRIPTEN_VERSION = "6.0.12"\n',
        }.items():
            (r / p).parent.mkdir(parents=True, exist_ok=True)
            (r / p).write_text(text, encoding="utf-8")
        rows = ["| gdtoolkit | 4.8.0 |", "| numpy | 2.5.5 |", "| Go | toolchain go1.27.5 |",
                "| github.com/coder/websocket | v1.8.16 |", "| FlatBuffers | v26.12.11 |", "| Catch2 | v3.16.1 |",
                "| yyjson | 0.13.0 |", "| `gltf-validator` | 2.0.0-dev.3.10 |", "| actionlint | v1.7.12 |", "| GUT | v9.7.1 |",
                "| playwright | 1.63.0 |", "| brotli | 1.2.1 |", "| Emscripten | 6.0.12 |"]
        (r / "VERSIONS.md").write_text("\n".join(rows) + "\n", encoding="utf-8")
        missing = docs_check.check_versions(r, {"GUT": "v9.7.1"})
        self.assertEqual(missing, ["VERSIONS.md: no row names sccache 0.21.0"])


if __name__ == "__main__":
    unittest.main()
