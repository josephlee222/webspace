"""Tests for the version files in tools/buildkit (run by `python tools/build.py test py`)."""

import unittest

from buildkit import version


class VersionFiles(unittest.TestCase):
    def test_wsd_version_file_matches_what_go_generate_writes(self):
        # The checked-in file comes from `go generate` (its Go test checks it
        # against VERSION), so a bump from build.py writes the same bytes.
        v = (version.ROOT / "VERSION").read_text().strip()
        self.assertEqual(version.VERSION_GO.read_text(), version.version_gen_go(v))

    def test_next_version(self):
        self.assertEqual(version.next_version("0.3.0", "patch"), "0.3.1")
        self.assertEqual(version.next_version("0.3.1", "minor"), "0.4.0")
        self.assertEqual(version.next_version("0.3.1", "major"), "1.0.0")

    def test_wsd_version_is_never_a_bare_commit(self):
        # A clone without tags used to report "3f2a1bc" (git describe --always).
        self.assertEqual(version.dev_version("0.4.0", "", "3f2a1bc", False), "0.4.0-dev+3f2a1bc")
        self.assertEqual(version.dev_version("0.4.0", "v0.4.0", "3f2a1bc", False), "0.4.0")
        self.assertEqual(version.dev_version("0.4.0", "v0.4.0", "3f2a1bc", True), "0.4.0-dev+3f2a1bc.dirty")
        self.assertEqual(version.dev_version("0.4.0", "v0.3.1", "", False), "0.4.0-dev")
        v = (version.ROOT / "VERSION").read_text().strip()
        self.assertTrue(version.version().startswith(v), version.version())
