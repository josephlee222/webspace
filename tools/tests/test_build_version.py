"""Tests for the version files in tools/build.py (run by `python tools/build.py test py`)."""

import importlib.util
import unittest
from pathlib import Path

_spec = importlib.util.spec_from_file_location("build", Path(__file__).resolve().parents[1] / "build.py")
build = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(build)


class VersionFiles(unittest.TestCase):
    def test_wsd_version_file_matches_what_go_generate_writes(self):
        # The checked-in file comes from `go generate` (its Go test checks it
        # against VERSION), so a bump from build.py writes the same bytes.
        v = (build.ROOT / "VERSION").read_text().strip()
        self.assertEqual(build.VERSION_GO.read_text(), build.version_gen_go(v))

    def test_next_version(self):
        self.assertEqual(build.next_version("0.3.0", "patch"), "0.3.1")
        self.assertEqual(build.next_version("0.3.1", "minor"), "0.4.0")
        self.assertEqual(build.next_version("0.3.1", "major"), "1.0.0")
