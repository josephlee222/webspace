"""Tests for the bundled sample setting in tools/build.py (run by `python tools/build.py test py`)."""

import importlib.util
import tempfile
import unittest
from pathlib import Path
from unittest import mock

_spec = importlib.util.spec_from_file_location("build", Path(__file__).resolve().parents[1] / "build.py")
build = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(build)


class BundledSample(unittest.TestCase):
    def _project(self, text: str):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        (Path(tmp.name) / "project.godot").write_text(text)
        return mock.patch.object(build, "CLIENT", Path(tmp.name))

    def test_the_repo_names_a_sample_that_exists(self):
        name = build.bundled_sample()
        self.assertTrue((build.ROOT / "samples" / name).is_dir(), name)

    def test_the_setting_picks_the_sample(self):
        with self._project('[application]\nbundled_sample="nope"\n\n[webspace]\n\nbundled_sample="farm"\n'):
            self.assertEqual(build.bundled_sample(), "farm")

    def test_plaza_when_unset(self):
        with self._project('[application]\nconfig/name="x"\n'):
            self.assertEqual(build.bundled_sample(), "plaza")

    def test_an_unknown_or_unsafe_name_is_refused(self):
        for bad in ["no_such_sample", "../server", ""]:
            with self.subTest(bad), self._project(f'[webspace]\nbundled_sample="{bad}"\n'), \
                    self.assertRaises(SystemExit):
                build.bundled_sample()


if __name__ == "__main__":
    unittest.main()
