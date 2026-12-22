"""Chromium steps of `build.py web-test` (web.py starts the servers and the
bot). The app prints what it is doing once a second (`--trace`, AppTrace), and
wsd's admin page says who is in the room and what was said, so nothing here
reads pixels. Software rendering is slow, hence the long waits."""

from __future__ import annotations

import base64
import hashlib
import json
import math
import os
import re
import time
import urllib.error
import urllib.request
from collections.abc import Callable
from pathlib import Path

TRACE = "webspace: trace "
# The graphics driver's notes about software rendering.
IGNORED = re.compile(r"GL Driver Message|GPU stall due to ReadPixels")
LINE = "hello from a browser"
NAME = "Browser"  # what the first visit types
APP_KEY = bytes(range(32))  # the person who scans the code
BROWSER_ARGS = [
    "--no-sandbox",
    "--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist",
    # The page and wsd are both on this machine.
    "--disable-features=LocalNetworkAccessChecks,LocalNetworkAccessChecksWebSockets",
    "--autoplay-policy=no-user-gesture-required",
]


class _Visit:
    """One open tab, with the plaza in it after `play`."""

    def __init__(self, ctx, name: str, log, problems: list[str]) -> None:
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

        def with_args(route) -> None:
            r = route.fetch()
            route.fulfill(response=r, body=r.text().replace('"args":[]', '"args":["--trace"]'))

        self.page.route(re.compile(r"/_play/plaza$"), with_args)

    def play(self, base: str) -> None:
        """Follows a shared link and presses Play in this browser."""
        self.page.goto(f"{base}/plaza")
        self.page.get_by_role("link", name="Play in this browser").click()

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


    def say_who(self) -> None:
        """Answers "Who is visiting?" (the name field has the keyboard)."""
        if self.until("asking who is visiting", lambda s: "visit" in s["screens"], 120):
            self.page.wait_for_timeout(1000)  # the field takes the keyboard on the next frame
            self.page.keyboard.type(NAME, delay=50)
            self.page.keyboard.press("Enter")


def run(base: str, other: str, out: Path, room: Callable[[], dict]) -> list[str]:
    """Returns the problems found. `other` is the server the gallery portal
    leads to; `room()` is wsd's view of the plaza on `base`."""
    from playwright.sync_api import sync_playwright

    problems: list[str] = []
    with sync_playwright() as p, open(out / "console.log", "w", encoding="utf-8") as log:
        browser = p.chromium.launch(executable_path=os.environ.get("WEBSPACE_CHROME") or None, args=BROWSER_ARGS)
        try:
            ctx = browser.new_context(viewport={"width": 960, "height": 540})
            first = _Visit(ctx, "first visit", log, problems)
            first.page.goto(f"{base}/plaza")
            first.page.screenshot(path=out / "space-page.png")
            first.play(base)
            first.until("showing a code for the app", lambda s: s["code"] != "", 120)
            first.page.screenshot(path=out / "who.png")
            first.say_who()
            _look_around(first, out, room, problems)
            key = _key(room())
            first.page.close()
            if key:
                back = _Visit(ctx, "second visit", log, problems)
                back.page.goto(f"{base}/_play/plaza#picnic_gate")
                if back.until("joining again", lambda s: s["room"] == "joined", 120) and _key(room()) != key:
                    problems.append("second visit: wsd sees another person, so the browser did not keep the identity")
                _back_and_forward(back)
                back.page.goto(f"{base}/_play/plaza#gallery_door")
                back.until("arriving at the gate", lambda s: s["room"] == "joined" and s["you"][2] < -20.0, 120)
                _take_portal(back, other, out, problems)
                back.page.close()
            ctx.close()

            app = browser.new_context(viewport={"width": 960, "height": 540})
            _scan(_Visit(app, "from the app", log, problems), base, room)
            app.close()

            private = browser.new_context(viewport={"width": 960, "height": 540})
            private.add_init_script("Object.defineProperty(window, 'indexedDB', {value: undefined})")
            blocked = _Visit(private, "nothing kept", log, problems)
            blocked.play(base)
            blocked.say_who()
            blocked.until("noticing that the browser keeps nothing",
                          lambda s: s["room"] == "joined" and not s["stored"], 120)
            blocked.page.wait_for_timeout(1500)
            blocked.page.screenshot(path=out / "nothing-kept.png")
            private.close()

            for file in ("index.js", "index.wasm", "index.pck"):
                _lose(browser, base, file, problems)
        finally:
            browser.close()
    return problems


def _lose(browser, base: str, file: str, problems: list[str]) -> None:
    """A download that fails ends in words and a way on, never in a bar that
    stands still."""
    page = browser.new_page()
    page.route(re.compile(re.escape(file)), lambda route: route.abort())
    page.goto(f"{base}/_play/plaza")
    try:
        page.get_by_role("button", name="Try again").wait_for(timeout=20_000)
    except Exception as e:  # Playwright's timeout
        problems.append(f"without {file}: the page says {page.inner_text('main')!r}: {e}")
    page.close()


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


def _back_and_forward(v: _Visit) -> None:
    """Each space on the way has its place in the browser's history, and
    something open over a space closes first."""
    v.page.mouse.click(480, 330)
    v.page.keyboard.down("s")  # the picnic door is right behind
    v.until("reaching the door", lambda s: s["you"][0] > 8.4, 60)
    v.page.keyboard.up("s")
    v.page.wait_for_timeout(2000)
    v.page.keyboard.press("Enter")

    def inside(path: str) -> Callable[[dict], bool]:
        return lambda s: path in s["space"] and s["room"] == "joined"

    v.until("going through the door", inside("/picnic"), 60)
    v.page.go_back()
    v.until("the browser's Back", inside("/plaza"), 60)
    v.page.go_forward()
    v.until("the browser's Forward", inside("/picnic"), 60)
    v.page.keyboard.press("Control+Comma")
    v.until("opening settings", lambda s: "settings" in s["screens"], 20)
    v.page.go_back()
    v.until("Back closing settings", lambda s: "settings" not in s["screens"] and "/picnic" in s["space"], 20)


def _scan(v: _Visit, base: str, room: Callable[[], dict]) -> None:
    """The app's side of a code, written again here from docs/identity.md: the
    browser becomes the person with APP_KEY, and the code works once."""
    from nacl.signing import SigningKey

    v.play(base)
    if not v.until("showing a code", lambda s: s["code"] != "", 120):
        return
    code = v.seen[-1]["code"]
    first, again = _answer(base, code), _answer(base, code)
    if (first, again) != (204, 409):
        v.problems.append(f"{v.name}: the code answered {first}, then {again}, not 204 and 409")
    v.until("joining as the app's person", lambda s: s["room"] == "joined" and "visit" not in s["screens"], 60)
    want = bytes(SigningKey(APP_KEY).verify_key)
    keys = [u["key"] for u in room()["users"] if u["name"] == "Ada"]
    if [_unbase64(k) for k in keys] != [want]:
        v.problems.append(f"{v.name}: wsd sees {keys}, not the app's key")


def _answer(base: str, link: str) -> int:
    """Seals APP_KEY for the browser that shows `link` and hands it to the server."""
    from nacl import bindings as b

    code = link.rsplit("/", 1)[1]
    receiver = _unbase64(code[22:])
    secret, nonce = os.urandom(32), os.urandom(24)
    sender = b.crypto_scalarmult_base(secret)
    key = hashlib.blake2b(b"webspace/handover/1" + b.crypto_scalarmult(secret, receiver) + sender + receiver,
                          digest_size=32).digest()
    who = json.dumps({"format": "webspace-handover/1", "seed": base64.b64encode(APP_KEY).decode(), "name": "Ada",
                      "avatar": "cy"}).encode()
    head = b"WSKH\x01\0\0\0" + sender + nonce
    box = b.crypto_aead_xchacha20poly1305_ietf_encrypt(who, head + base.encode(), nonce, key)
    message = base64.urlsafe_b64encode(head + box[-16:] + box[:-16]).decode().rstrip("=")
    put = urllib.request.Request(f"{base}/api/handover/{code[:22]}", method="PUT",
                                 data=json.dumps({"message": message}).encode(),
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.build_opener(urllib.request.ProxyHandler({})).open(put, timeout=10) as r:
            return r.status
    except urllib.error.HTTPError as e:
        return e.code


def _unbase64(text: str) -> bytes:
    text = text.replace("-", "+").replace("_", "/")
    return base64.b64decode(text + "=" * (-len(text) % 4))


def _take_portal(v: _Visit, other: str, out: Path, problems: list[str]) -> None:
    """Backs into the gate right behind the arrival spot. The gallery is on
    another server, over plain http, so the portal waits for a yes and the tab
    ends up on that server's page for it."""
    v.page.mouse.click(480, 330)
    v.page.keyboard.down("s")
    v.until("reaching the gate", lambda s: s["you"][2] < -26.4, 60)
    v.page.keyboard.up("s")
    v.page.wait_for_timeout(3000)  # the card asks the server about the space first
    v.page.screenshot(path=out / "portal.png")
    v.page.keyboard.press("Enter")
    try:
        v.page.wait_for_url(re.compile(re.escape(f"{other}/plaza")), timeout=60_000)
        v.page.get_by_role("link", name="Play in this browser").wait_for(timeout=10_000)
    except Exception as e:  # Playwright's timeout
        problems.append(f"{v.name}: the portal did not lead to the other server's page, but to {v.page.url}: {e}")


def _key(room: dict) -> str:
    return next((u["key"] for u in room["users"] if u["name"] == NAME), "")
