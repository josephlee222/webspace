"""CI upkeep over the GitHub API: the red-main issue, how long runs take."""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys


def gh_api(path: str) -> dict:
    p = subprocess.run(["gh", "api", "-X", "GET", path], capture_output=True, text=True)
    if p.returncode != 0:
        sys.exit(f"gh api {path} failed: {p.stderr.strip()}")
    return json.loads(p.stdout)


def gh_write(method: str, path: str, body: dict) -> dict:
    p = subprocess.run(["gh", "api", "-X", method, path, "--input", "-"], input=json.dumps(body),
                       capture_output=True, text=True)
    if p.returncode != 0:
        sys.exit(f"gh api {method} {path} failed: {p.stderr.strip()}")
    return json.loads(p.stdout or "{}")

MAIN_RED_LABEL = "main-red"


def failed_jobs(jobs: list[dict]) -> list[dict]:
    """The jobs that make a run red. One that GitHub cancelled before any
    machine took it (hosted Macs are often all busy) says nothing about the
    code, though it turns the whole run into a failure."""
    def ran(job: dict) -> bool:
        return bool(job.get("runner_name") or job.get("steps"))
    return [j for j in jobs if j["conclusion"] in ("failure", "timed_out") or (j["conclusion"] == "cancelled" and ran(j))]


def cmd_main_alert(run_id: str, dry_run: bool) -> None:
    """A finished run on main (push or nightly) keeps one open issue per
    workflow up to date: opened, or commented on, when the run fails, and
    closed when the workflow is green again. The release gate only reads the
    newest run, so without this a failure between merges goes unseen."""
    repo = os.environ.get("GITHUB_REPOSITORY", "josephlee222/webspace")
    run_ = gh_api(f"repos/{repo}/actions/runs/{run_id}")
    name, result, sha = run_["name"], run_["conclusion"], run_["head_sha"][:7]
    title = f"main is red: {name}"
    issues = gh_api(f"repos/{repo}/issues?state=open&labels={MAIN_RED_LABEL}&per_page=100")
    issue = next((i for i in issues if i["title"] == title and "pull_request" not in i), None)

    def act(what: str, method: str, path: str, body: dict) -> None:
        print(what)
        if not dry_run:
            gh_write(method, path, body)

    jobs, bad = [], []
    if result == "failure":
        jobs = gh_api(f"repos/{repo}/actions/runs/{run_id}/jobs?per_page=100")["jobs"]
        bad = failed_jobs(jobs)
        if jobs and not bad:
            print(f"{name}: only jobs that no machine took are missing, so it counts as green")
            result = "success"
    if result == "success":
        if issue:
            act(f"closing #{issue['number']}: {name} is green at {sha}", "POST",
                f"repos/{repo}/issues/{issue['number']}/comments",
                {"body": f"Green again at {sha}: {run_['html_url']}"})
            act("", "PATCH", f"repos/{repo}/issues/{issue['number']}", {"state": "closed"})
        else:
            print(f"{name} is green at {sha}; no open issue")
        return
    if result not in ("failure", "timed_out", "startup_failure"):
        print(f"{name} ended {result}; nothing to report")
        return
    lines = [f"- [{j['name']}]({j['html_url']}): {j['conclusion']}" for j in bad] or ["- (no failed job listed)"]
    text = (f"[{name} run {run_['run_number']}]({run_['html_url']}) on {sha} "
            f"({run_['event']}) ended {result}.\n\n" + "\n".join(lines))
    if issue:
        act(f"commenting on #{issue['number']}", "POST", f"repos/{repo}/issues/{issue['number']}/comments",
            {"body": text})
        return
    if not dry_run:
        subprocess.run(["gh", "api", "-X", "POST", f"repos/{repo}/labels", "-f", f"name={MAIN_RED_LABEL}",
                        "-f", "color=d73a4a", "-f", "description=A workflow on main failed"],
                       capture_output=True)  # already there: 422, fine
    act(f"opening: {title}", "POST", f"repos/{repo}/issues",
        {"title": title, "labels": [MAIN_RED_LABEL],
         "body": text + "\n\nThis issue closes itself when the workflow is green on main again."})
    print(text)

CI_WORKFLOWS = ("client", "server", "samples", "ci")
# Weekly alert (alerts.yml): a client pull request's checks should finish in
# this many minutes (asks for 4.5).
CI_PR_LIMIT_MIN = 5.0


def _iso(t: str) -> float:
    from datetime import datetime
    return datetime.fromisoformat(t.replace("Z", "+00:00")).timestamp()


def ci_run_minutes(repo: str, run: dict) -> float | None:
    """Wall time of a finished run: its first job start to its last job end
    (queueing before the first job is left out)."""
    jobs = gh_api(f"repos/{repo}/actions/runs/{run['id']}/jobs?per_page=100")["jobs"]
    done = [j for j in jobs if j.get("started_at") and j.get("completed_at") and j["conclusion"] != "skipped"]
    if not done:
        return None
    return (max(_iso(j["completed_at"]) for j in done) - min(_iso(j["started_at"]) for j in done)) / 60


def cmd_ci_times(runs: int, alert: bool) -> None:
    """Each workflow's median wall time over its last RUNS successful pull
    request and main runs, from the GitHub API (needs gh). With --alert, opens
    (or updates) an issue labelled ci-slow when client pull requests take
    longer than CI_PR_LIMIT_MIN, and closes it when they are back under."""
    import statistics
    repo = os.environ.get("GITHUB_REPOSITORY", "josephlee222/webspace")
    rows, client_pr = [], None
    for wf in CI_WORKFLOWS:
        for event, label in (("pull_request", "pull requests"), ("push", "main")):
            found = gh_api(f"repos/{repo}/actions/workflows/{wf}.yml/runs?event={event}&status=success"
                           f"&per_page={runs}")["workflow_runs"]
            times = [t for t in (ci_run_minutes(repo, r) for r in found) if t is not None]
            if not times:
                continue
            med = statistics.median(times)
            rows.append((wf, label, len(times), med, max(times)))
            if wf == "client" and event == "pull_request":
                client_pr = med
    print(f"{'workflow':<10} {'runs':<14} {'n':>3} {'median':>8} {'slowest':>8}")
    for wf, label, n, med, top in rows:
        print(f"{wf:<10} {label:<14} {n:>3} {med:>6.1f} m {top:>6.1f} m")
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as f:
            f.write("| Workflow | Runs | n | Median | Slowest |\n| --- | --- | --- | --- | --- |\n")
            for wf, label, n, med, top in rows:
                f.write(f"| {wf} | {label} | {n} | {med:.1f} min | {top:.1f} min |\n")
    if not alert or client_pr is None:
        return
    title = "CI is slow: client pull request checks"
    issues = gh_api(f"repos/{repo}/issues?state=open&labels=ci-slow&per_page=100")
    issue = next((i for i in issues if i["title"] == title and "pull_request" not in i), None)
    if client_pr <= CI_PR_LIMIT_MIN:
        print(f"client pull requests: median {client_pr:.1f} min, within {CI_PR_LIMIT_MIN} min")
        if issue:
            gh_write("POST", f"repos/{repo}/issues/{issue['number']}/comments",
                     {"body": f"Back to a median of {client_pr:.1f} min."})
            gh_write("PATCH", f"repos/{repo}/issues/{issue['number']}", {"state": "closed"})
        return
    text = (f"The median client pull request run over the last {runs} green runs took {client_pr:.1f} min "
            f"(limit {CI_PR_LIMIT_MIN} min). Find the slow job in `python tools/build.py ci-times` and the "
            "runs' job timings.")
    if issue:
        gh_write("POST", f"repos/{repo}/issues/{issue['number']}/comments", {"body": text})
    else:
        subprocess.run(["gh", "api", "-X", "POST", f"repos/{repo}/labels", "-f", "name=ci-slow",
                        "-f", "color=fbca04", "-f", "description=CI takes longer than its target"],
                       capture_output=True)  # already there: 422, fine
        gh_write("POST", f"repos/{repo}/issues", {"title": title, "labels": ["ci-slow"],
                                                  "body": text + "\n\nThis issue closes itself when CI is fast again."})
    print(text)


def add_commands(sub: argparse._SubParsersAction) -> None:
    p = sub.add_parser("main-alert", help="CI: open, update or close the issue for a red workflow on main")
    p.add_argument("--run-id", required=True, help="the finished workflow run")
    p.add_argument("--dry-run", action="store_true", help="print what would change")
    p.set_defaults(run=lambda a: cmd_main_alert(a.run_id, a.dry_run))

    p = sub.add_parser("ci-times", help="median wall time of each workflow's recent green runs (GitHub API)")
    p.add_argument("--runs", type=int, default=10, metavar="N", help="runs per workflow and event (default 10)")
    p.add_argument("--alert", action="store_true", help="CI: open or close the ci-slow issue")
    p.set_defaults(run=lambda a: cmd_ci_times(a.runs, a.alert))
