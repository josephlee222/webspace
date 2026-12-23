"""Which jobs make a run on main red (build.py main-alert)."""

import unittest

from buildkit.ci import failed_jobs


def job(name: str, conclusion: str, runner: str = "", steps: int = 0) -> dict:
    return {"name": name, "conclusion": conclusion, "runner_name": runner, "steps": [{}] * steps}


class FailedJobs(unittest.TestCase):
    def names(self, *jobs: dict) -> list[str]:
        return [j["name"] for j in failed_jobs(list(jobs))]

    def test_a_job_no_machine_took_is_not_a_failure(self) -> None:
        self.assertEqual(self.names(job("ios", "cancelled"), job("gut", "success", "r1", 5)), [])

    def test_failures_and_stopped_jobs_are(self) -> None:
        self.assertEqual(self.names(job("gut", "failure", "r1", 5), job("web", "cancelled", "r2", 3),
                                    job("core", "timed_out", "r3", 2), job("city", "skipped")),
                         ["gut", "web", "core"])


if __name__ == "__main__":
    unittest.main()
