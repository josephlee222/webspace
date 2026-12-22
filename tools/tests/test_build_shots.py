"""Tests for `build.py shots` options (run by `python tools/build.py test py`)."""

import unittest

from buildkit import pictures


class ShotPeople(unittest.TestCase):
    def test_views_are_grouped_by_space(self):
        self.assertEqual(pictures.shot_people(["plaza:lobby", "farm:gate", "plaza:fountain"]),
                         {"plaza": ["lobby", "fountain"], "farm": ["gate"]})

    def test_none_asked(self):
        self.assertEqual(pictures.shot_people([]), {})

    def test_a_bad_item_is_refused(self):
        for bad in ["plaza", "plaza:", ":lobby", "a:b:c"]:
            with self.subTest(bad), self.assertRaises(SystemExit):
                pictures.shot_people([bad])


if __name__ == "__main__":
    unittest.main()
