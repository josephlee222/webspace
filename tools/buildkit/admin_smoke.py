"""Chromium smoke test of the wsd admin page.

`python tools/build.py admin-test` starts wsd and calls run() for an empty
and a busy server. Every tab is opened at a desktop and a phone width; a
few actions run (open a room's logic, a person's card, the ban sheet, a
broadcast). Any console error, uncaught exception or failed request fails
the run. Screenshots go to the output folder for review.

Needs the playwright package; the browser is WEBSPACE_CHROME when set,
otherwise Playwright's own Chromium (python -m playwright install chromium).
"""

from __future__ import annotations

import os
from pathlib import Path

TABS = ["overview", "rooms", "people", "reports", "builds", "saved", "spaces", "settings"]
SIZES = {"desktop": (1440, 900), "phone": (390, 844)}


def run(base: str, out: Path, scenario: str, token: str, source_zip: Path | None = None) -> list[str]:
    """Visits every tab of base/admin/ and returns the problems found."""
    from playwright.sync_api import sync_playwright

    out.mkdir(parents=True, exist_ok=True)
    problems: list[str] = []
    exe = os.environ.get("WEBSPACE_CHROME") or None
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=exe, args=["--no-sandbox"])
        try:
            for size, (w, h) in SIZES.items():
                ctx = browser.new_context(viewport={"width": w, "height": h}, device_scale_factor=1,
                                          is_mobile=size == "phone", has_touch=size == "phone",
                                          # A proxy header makes the page treat us as remote: sign in like a person.
                                          extra_http_headers={"X-Forwarded-For": "203.0.113.9"})
                page = ctx.new_page()
                where = f"{scenario}/{size}"
                page.on("console", lambda m, where=where: problems.append(
                    f"{where}: console {m.type}: {m.text} ({(m.location or {}).get('url', '')})")
                        if m.type in ("error", "warning") else None)
                page.on("pageerror", lambda e, where=where: problems.append(f"{where}: uncaught {e}"))
                page.on("response", lambda r, where=where: problems.append(f"{where}: {r.status} {r.url}")
                        if r.status >= 400 and not r.url.endswith("/api/login") else None)
                page.goto(base + "/admin/")
                page.fill("#login-token", "wrong-token-wrong-token")
                page.click("button[type=submit]")
                page.wait_for_selector("#login-error:not([hidden])")
                problems[:] = [x for x in problems if "403" not in x]  # the wrong token is expected
                page.fill("#login-token", token)
                page.click("button[type=submit]")
                page.wait_for_selector("#tab-overview .tile", timeout=10000)
                for tab in TABS:
                    page.goto(base + "/admin/#" + tab)
                    page.wait_for_selector(f"#tab-{tab}:not([hidden])")
                    page.wait_for_timeout(700)
                    _check_tab(page, tab, where, problems)
                    page.screenshot(path=str(out / f"{scenario}-{size}-{tab}.png"))
                if scenario == "busy":
                    _busy_steps(page, base, out, where, size, problems)
                    _remix_steps(page, base, out, where, size, problems)
                if source_zip and size == "desktop":
                    _creator_steps(page, base, out, where, source_zip, problems)
                page.click("#rail-logout" if size == "desktop" else "#phone-more")
                if size == "phone":
                    page.click("#menu-logout")
                page.wait_for_selector("#login-token", timeout=5000)
                ctx.close()
        finally:
            browser.close()
    return problems


def _check_tab(page, tab: str, where: str, problems: list[str]) -> None:
    if page.locator(f"#tab-{tab} .state.error").count():
        problems.append(f"{where}: the {tab} tab shows an error: {page.inner_text(f'#tab-{tab} .state.error')}")
    # Nothing may stick out sideways on a phone.
    over = page.evaluate("document.documentElement.scrollWidth - document.documentElement.clientWidth")
    if over > 1:
        problems.append(f"{where}: the {tab} tab scrolls sideways by {over} px")


def _creator_steps(page, base: str, out: Path, where: str, source_zip: Path, problems: list[str]) -> None:
    """[creator] on: make a space, upload a zipped source, build, publish,
    and make an invite link with its QR code."""
    page.goto(base + "/admin/#spaces")
    page.wait_for_selector("#tab-spaces .creator:not([hidden])", timeout=10000)
    page.click("#tab-spaces .creator button:has-text('New space')")
    page.fill("#sheet-path", "/made-here")
    page.fill("#sheet-name", "Made here")
    page.click(".sheet button[type=submit]")
    card = "#tab-spaces .creator .space-card:has-text('/made-here')"
    page.wait_for_selector(card)
    with page.expect_file_chooser() as chooser:
        page.click(card + " button:has-text('Upload source')")
    chooser.value.set_files(str(source_zip))
    page.wait_for_selector(".sheet .build-report", timeout=90000)
    page.screenshot(path=str(out / "creator-draft-report.png"))
    if not page.locator(".sheet .build-report .good-text").count():
        problems.append(f"{where}: the starter source did not build: {page.inner_text('.sheet .build-report')}")
        page.keyboard.press("Escape")
        return
    page.click(".sheet button[type=submit]")  # Publish
    page.wait_for_selector(card + " .good-text:has-text('Live: revision 1')", timeout=10000)
    if page.request.get(base + "/made-here/space.json").status != 200:
        problems.append(f"{where}: the published space is not served")
    page.click(card + " button:has-text('Remixing')")
    page.click(".sheet .segmented button:has-text('Anyone')")
    page.screenshot(path=str(out / "creator-remixing.png"))
    page.click(".sheet button[type=submit]")
    page.wait_for_selector(card + ":has-text('anyone may remix')", timeout=10000)
    info = page.request.get(base + "/api/create/remix?path=/made-here")
    if info.status != 200 or info.json().get("who") != "anyone":
        problems.append(f"{where}: remixing was not opened: {info.status}")
    page.click("#tab-spaces .creator button:has-text('Make invite link')")
    page.click(".sheet button[type=submit]")
    page.wait_for_selector(".sheet .invite img.qr")
    if "webspace://" not in page.input_value(".sheet .invite input"):
        problems.append(f"{where}: the invite link is not a webspace:// link")
    page.screenshot(path=str(out / "creator-invite.png"))
    page.keyboard.press("Escape")
    page.wait_for_selector(".sheet", state="detached")
    page.screenshot(path=str(out / "creator-spaces.png"), full_page=True)


def _remix_steps(page, base: str, out: Path, where: str, size: str, problems: list[str]) -> None:
    """Answers one of the requests to remix a creator space (two on a
    computer, the one left on a phone)."""
    page.goto(base + "/admin/#spaces")
    card = "#tab-spaces .creator .space-card:has-text('/made-here')"
    asked = 2 if size == "desktop" else 1
    page.click(card + f" button:has-text('Remixing ({asked})')")
    page.screenshot(path=str(out / f"creator-requests-{size}.png"))
    page.click(".sheet .row-buttons button:text-is('Allow') >> nth=0" if size == "desktop" else ".sheet button:has-text('Not now')")
    page.wait_for_selector(".sheet td:has-text('Allowed')" if size == "desktop" else ".sheet td.row-buttons:has-text('Not now')")
    page.click(".sheet button[type=submit]")
    page.wait_for_selector(".sheet", state="detached")
    try:
        page.wait_for_selector(card + f" button:text-is('{'Remixing (1)' if size == 'desktop' else 'Remixing'}')", timeout=10000)
    except Exception as e:  # noqa: BLE001 - reported with the others
        problems.append(f"{where}: an answered request still counts: {e}")


def _busy_steps(page, base: str, out: Path, where: str, size: str, problems: list[str]) -> None:
    page.goto(base + "/admin/#rooms")
    page.wait_for_selector(".room-item")
    page.click(".room-item >> nth=0")
    page.wait_for_selector(".room-detail .subtabs")
    page.click(".room-detail .subtabs button:has-text('Players')")
    page.wait_for_timeout(400)
    page.screenshot(path=str(out / f"busy-{size}-room-players.png"))
    page.goto(base + "/admin/#people")
    page.wait_for_selector("#tab-people tbody tr")
    page.click("#tab-people tbody tr >> nth=0")
    page.wait_for_selector(".drawer:not([hidden])")
    page.wait_for_timeout(300)
    page.screenshot(path=str(out / f"busy-{size}-person.png"))
    page.click(".drawer button:has-text('Ban')")
    page.wait_for_selector(".sheet")
    page.click(".sheet .segmented button:has-text('1 hour')")
    if "1 hour" not in page.inner_text(".sheet button[type=submit]"):
        problems.append(f"{where}: the ban sheet's button does not follow the length")
    page.screenshot(path=str(out / f"busy-{size}-ban-sheet.png"))
    page.keyboard.press("Escape")
    page.wait_for_selector(".sheet", state="detached")
    page.goto(base + "/admin/#builds")
    page.wait_for_selector("#tab-builds .build-card canvas", timeout=10000)
    if page.evaluate("[...document.querySelectorAll('#tab-builds .build-card canvas')].every(c => !c.width)"):
        problems.append(f"{where}: the Builds tab drew no canvas pictures")
    clear = page.locator("#tab-builds .build-card button:has-text('Clear'):not([disabled])")
    if clear.count():  # a canvas with blocks: the bots build from their first seconds
        clear.first.click()
        page.wait_for_selector(".sheet")
        page.screenshot(path=str(out / f"busy-{size}-clear-sheet.png"))
        page.keyboard.press("Escape")
        page.wait_for_selector(".sheet", state="detached")
    view = page.locator("#tab-builds tbody button:has-text('View')")
    if view.count():
        view.first.click()
        page.wait_for_selector("#tab-builds tr.build-preview:not([hidden]) canvas")
    page.screenshot(path=str(out / f"busy-{size}-builds.png"), full_page=True)
    page.goto(base + "/admin/#overview")
    page.wait_for_selector(".chip-button")
    page.click(".chip-button >> nth=1")
    page.click(".broadcast button[type=submit]")
    page.wait_for_selector("#toast:not([hidden])")
    if "Broadcast sent" not in page.inner_text("#toast"):
        problems.append(f"{where}: broadcast toast says {page.inner_text('#toast')!r}")
    page.wait_for_timeout(300)
    page.screenshot(path=str(out / f"busy-{size}-broadcast.png"))
