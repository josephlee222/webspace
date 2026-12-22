"""Chromium steps of `build.py web-test` (web.py starts the servers and the
bot). The app prints what it is doing once a second (`--trace`, AppTrace), and
wsd's admin page says who is in the room and what was said, so nothing here
reads pixels. Software rendering is slow, hence the long waits."""

from __future__ import annotations

import json
import math
import os
import re
import time
from collections.abc import Callable
from pathlib import Path

TRACE = "webspace: trace "
# The graphics driver's notes about software rendering.
IGNORED = re.compile(r"GL Driver Message|GPU stall due to ReadPixels")
LINE = "hello from a browser"
BROWSER_ARGS = [
    "--no-sandbox",
    "--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist",
    # The page and wsd are both on this machine.
    "--disable-features=LocalNetworkAccessChecks,LocalNetworkAccessChecksWebSockets",
    "--autoplay-policy=no-user-gesture-required",
]


class _Visit:
    """One open tab with the plaza in it."""

    def __init__(self, ctx, base: str, page_path: str, name: str, log, problems: list[str]) -> None:
        self.name, self.problems = name, problems
        self.seen: list[dict] = []
        self.page = ctx.new_page()
        start = time.monotonic()

        def heard(kind: str, text: str) -> None:
            if IGNORED.search(text):
                return
            log.write(f"{name} {time.monotonic() - start:6.1f} {kind}: {text}\n")
            if text.startswith(TRACE):
                self.seen.append(json.loads(text.removeprefix(TRACE)))
            elif kind in ("error", "warning", "pageerror"):
                problems.append(f"{name}: {kind}: {text[:500]}")

        self.page.on("console", lambda m: heard(m.type, m.text))
        self.page.on("pageerror", lambda e: heard("pageerror", str(e)))
        self.page.on("crash", lambda _p: problems.append(f"{name}: the tab crashed"))
        args = json.dumps(["--", f"--url={base}/plaza", "--trace", "--name=Browser"])

        def with_args(route) -> None:
            r = route.fetch()
            route.fulfill(response=r, body=r.text().replace('"args":[]', f'"args":{args}'))

        self.page.route(re.compile(re.escape(page_path) + "$"), with_args)
        self.page.goto(base + page_path)

    def until(self, what: str, ok: Callable[[dict], bool], seconds: float) -> bool:
        """Waits for a trace line that `ok` likes, from the latest one on; a
        problem when none comes."""
        at = max(len(self.seen) - 1, 0)
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            for state in self.seen[at:]:
                at += 1
                if ok(state):
                    return True
            self.page.wait_for_timeout(200)
        last = json.dumps(self.seen[-1]) if self.seen else "nothing"
        self.problems.append(f"{self.name}: {what} did not happen in {seconds:.0f} s; last seen: {last}")
        return False


def run(base: str, page_path: str, out: Path, room: Callable[[], dict]) -> list[str]:
    """Returns the problems found. `room()` is wsd's view of the plaza."""
    from playwright.sync_api import sync_playwright

    problems: list[str] = []
    with sync_playwright() as p, open(out / "console.log", "w", encoding="utf-8") as log:
        browser = p.chromium.launch(executable_path=os.environ.get("WEBSPACE_CHROME") or None, args=BROWSER_ARGS)
        try:
            ctx = browser.new_context(viewport={"width": 960, "height": 540})
            first = _Visit(ctx, base, page_path, "first visit", log, problems)
            _look_around(first, out, room, problems)
            key = _key(room())
            first.page.close()
            if key:
                back = _Visit(ctx, base, page_path, "second visit", log, problems)
                if back.until("joining again", lambda s: s["room"] == "joined", 120) and _key(room()) != key:
                    problems.append("second visit: wsd sees another person, so the browser did not keep the identity")
                back.page.close()
            ctx.close()

            private = browser.new_context(viewport={"width": 960, "height": 540})
            private.add_init_script("Object.defineProperty(window, 'indexedDB', {value: undefined})")
            blocked = _Visit(private, base, page_path, "nothing kept", log, problems)
            blocked.until("noticing that the browser keeps nothing",
                          lambda s: s["room"] == "joined" and not s["stored"], 120)
            blocked.page.wait_for_timeout(1500)
            blocked.page.screenshot(path=out / "nothing-kept.png")
            private.close()
        finally:
            browser.close()
    return problems


def _look_around(v: _Visit, out: Path, room: Callable[[], dict], problems: list[str]) -> None:
    if not v.until("joining the plaza", lambda s: s["room"] == "joined", 120):
        v.page.screenshot(path=out / "plaza.png")
        return
    v.until("meeting the bot", lambda s: len(s["others"]) == 1, 20)
    start = v.seen[-1]["you"]
    v.page.mouse.click(480, 330)
    v.page.keyboard.down("w")
    v.until("walking", lambda s: math.dist(s["you"], start) > 2.0, 60)
    v.page.keyboard.up("w")
    v.page.keyboard.press("Enter")
    v.page.wait_for_timeout(1000)  # the chat box opens on the next frame, which can take long here
    v.page.keyboard.type(LINE, delay=50)
    v.page.keyboard.press("Enter")
    for _ in range(50):
        if any(line.get("text") == LINE for line in room()["chat"] or []):
            break
        v.page.wait_for_timeout(200)
    else:
        problems.append(f"{v.name}: the chat line did not reach the room")
    v.page.wait_for_timeout(1000)
    v.page.screenshot(path=out / "plaza.png")


def _key(room: dict) -> str:
    return next((u["key"] for u in room["users"] if u["name"] == "Browser"), "")
