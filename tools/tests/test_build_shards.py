"""Tests for the GUT shard split in tools/build.py (run by `python tools/build.py test py`)."""

import importlib.util
import unittest
from pathlib import Path

_spec = importlib.util.spec_from_file_location("build", Path(__file__).resolve().parents[1] / "build.py")
build = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(build)


class SplitShards(unittest.TestCase):
    def test_every_script_lands_in_exactly_one_shard(self):
        scripts = [f"res://tests/test_{i}.gd" for i in range(17)]
        shards = build.split_shards(scripts, 3, {})
        self.assertEqual(sorted(s for sh in shards for s in sh), sorted(scripts))
        self.assertEqual(len(shards), 3)

    def test_slow_scripts_are_spread(self):
        times = {"test_a.gd": 40.0, "test_b.gd": 30.0, "test_c.gd": 10.0, "test_d.gd": 10.0, "test_e.gd": 10.0}
        scripts = ["res://tests/" + n for n in times]
        a, b = build.split_shards(scripts, 2, times)
        load = [sum(times[s.removeprefix("res://tests/")] for s in sh) for sh in (a, b)]
        self.assertEqual(sorted(load), [50.0, 50.0])

    def test_unknown_scripts_count_as_the_median(self):
        times = {"test_a.gd": 1.0, "test_b.gd": 5.0, "test_c.gd": 9.0}
        scripts = ["res://tests/test_a.gd", "res://tests/test_b.gd", "res://tests/test_c.gd",
                   "res://tests/test_new.gd"]
        shards = build.split_shards(scripts, 2, times)
        # 9 alone; 5 (new, as the median) + 5 + 1 would be 11, so 9 + 1 and 5 + 5.
        loads = sorted(sum(times.get(s.removeprefix("res://tests/"), 5.0) for s in sh) for sh in shards)
        self.assertEqual(loads, [10.0, 10.0])

    def test_shard_argument(self):
        self.assertEqual(build.parse_shard("2/3"), (2, 3))
        self.assertIsNone(build.parse_shard(None))
        for bad in ("0/2", "3/2", "a/b", "2"):
            with self.assertRaises(SystemExit):
                build.parse_shard(bad)


if __name__ == "__main__":
    unittest.main()
