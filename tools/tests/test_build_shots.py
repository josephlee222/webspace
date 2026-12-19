"""Tests for `build.py shots` options (run by `python tools/build.py test py`)."""

import importlib.util
import unittest
from pathlib import Path

_spec = importlib.util.spec_from_file_location("build", Path(__file__).resolve().parents[1] / "build.py")
build = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(build)


class ShotPeople(unittest.TestCase):
    def test_views_are_grouped_by_space(self):
        self.assertEqual(build.shot_people(["plaza:lobby", "farm:gate", "plaza:fountain"]),
                         {"plaza": ["lobby", "fountain"], "farm": ["gate"]})

    def test_none_asked(self):
        self.assertEqual(build.shot_people([]), {})

    def test_a_bad_item_is_refused(self):
        for bad in ["plaza", "plaza:", ":lobby", "a:b:c"]:
            with self.subTest(bad), self.assertRaises(SystemExit):
                build.shot_people([bad])


if __name__ == "__main__":
    unittest.main()
