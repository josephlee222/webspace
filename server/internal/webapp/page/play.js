// The page that runs the app: starts the engine, shows how the download goes,
// says in plain words why it can't run, and gives the app `webspacePage` for
// what only the page can do (web_page.gd is its other side).
"use strict";

(function () {
    const start = JSON.parse(document.getElementById("start").textContent);
    const cover = document.getElementById("cover");
    const say = document.getElementById("say");
    const progress = document.getElementById("progress");

    // `again`: whether another try can help.
    function stop(text, again) {
        cover.hidden = false;
        say.textContent = text;
        progress.hidden = true;
        document.getElementById("ways").hidden = false;
        document.getElementById("again").hidden = !again;
    }

    function failed(e) {
        console.error(e);
        stop("The app didn't start. Check your connection and try again, or open the space in the app.", true);
    }

    // Why this browser can't run the app, or "".
    function missing() {
        if (!window.isSecureContext) {
            return "Browsers only run the app over a secure address (https://), and this server's isn't one. Open the space in the app.";
        }
        if (typeof WebAssembly !== "object" || !Engine.isWebGLAvailable(2)) {
            return "This browser can't show 3D. Update it or turn on hardware acceleration, or open the space in the app.";
        }
        if (!window.crossOriginIsolated || typeof SharedArrayBuffer === "undefined") {
            return "This browser doesn't let the app use threads here. Open the page in a tab of its own in an up-to-date browser, or open the space in the app.";
        }
        return "";
    }

    // The browser's Back and Forward walk through the spaces: each has an entry
    // of its own, numbered by `at`. Something open over a space (a panel, a
    // menu) puts a guard entry on top, so that Back closes that first.
    let at = history.state?.at ?? 0;
    let shown = false; // a space has been on screen, so the next one is a new entry
    let moving = false; // Back or Forward asked for the space that opens next
    let over = false;
    let app = {}; // what the app listens to: {move(address, step), back()}

    window.addEventListener("popstate", (e) => {
        const to = e.state?.at ?? at + 1; // none: the address was edited by hand
        if (to === at) {
            if (e.state.guard) return; // Forward onto an old guard
            if (over) {
                history.pushState({ at, guard: true }, "");
                app.back?.();
            } else {
                history.back(); // what the guard was for has closed
            }
            return;
        }
        const step = to - at;
        at = to;
        moving = true;
        app.move?.(location.origin + location.pathname.slice(start.play.length) + location.search + location.hash, step);
    });

    // Shortcuts that belong to the browser stay with it: the engine would take
    // every key.
    const browserKeys = new Set(["t", "n", "w", "r", "l", "d", "h", "j", "p", "Tab", "+", "-", "=", "0"]);
    for (const type of ["keydown", "keyup"]) {
        window.addEventListener(type, (e) => {
            const own = ["F5", "F11", "F12"].includes(e.key) || ((e.ctrlKey || e.metaKey) && browserKeys.has(e.key.length === 1 ? e.key.toLowerCase() : e.key)) ||
                ((e.altKey || e.metaKey) && ["ArrowLeft", "ArrowRight"].includes(e.key));
            if (own) e.stopImmediatePropagation();
        }, true);
    }

    globalThis.webspacePage = {
        listen(move, back) {
            app = { move, back };
        },
        // The space now open, so that a reload, a bookmark or a copied address
        // is the one on screen.
        show(address, title) {
            const url = new URL(address);
            if (url.origin === location.origin) {
                const to = start.play + url.pathname + url.search + url.hash;
                const same = to === location.pathname + location.search + location.hash;
                if (!shown || moving || same) {
                    history.replaceState({ ...history.state, at }, "", to);
                } else if (history.state?.guard) {
                    history.replaceState({ at: ++at }, "", to);
                } else {
                    history.pushState({ at: ++at }, "", to);
                }
            }
            shown = true;
            moving = false;
            document.title = title ? `${title} · 3D Webspace` : "3D Webspace";
        },
        // Whether something is open over the space.
        cover(on) {
            over = on;
            if (on && !history.state?.guard) history.pushState({ at, guard: true }, "");
        },
        // The device's own share sheet; false where the browser has none.
        share(address, title) {
            if (!navigator.share) return false;
            navigator.share({ title, url: address }).catch(() => {}); // closed without sharing
            return true;
        },
        canFillScreen() {
            return Boolean(document.fullscreenEnabled || document.webkitFullscreenEnabled);
        },
        // A file from this device: done(name, size, bytes), without bytes when
        // it is larger than `most`, with nothing when none was picked.
        // `accept` is the input's list (".glb,.vrm").
        pick(accept, most, done) {
            const input = document.createElement("input");
            input.type = "file";
            input.accept = accept;
            input.addEventListener("cancel", () => done());
            input.addEventListener("change", async () => {
                const file = input.files[0];
                if (!file) done();
                else if (file.size > most) done(file.name, file.size);
                else done(file.name, file.size, await file.arrayBuffer());
            });
            input.click();
        },
        // The installed app, through a webspace:// link.
        openApp(link) {
            location.href = link;
        },
        // Another server's space: its own page, with its own app.
        leave(address) {
            location.assign(address);
        },
        reload() {
            location.reload();
        },
    };

    document.getElementById("again").addEventListener("click", () => location.reload());
    // Back to a page the browser kept as it was: its room has moved on.
    window.addEventListener("pageshow", (e) => { if (e.persisted) location.reload(); });

    if (typeof Engine === "undefined") {
        failed(new Error("index.js did not load"));
        return;
    }
    const why = missing();
    if (why) {
        stop(why, false);
        return;
    }
    // The engine drops some errors on the way (a download that ends early):
    // while the cover is up, any of them means that the app isn't coming.
    window.addEventListener("unhandledrejection", (e) => { if (!cover.hidden) failed(e.reason); });
    const config = start.config;
    const url = location.origin + start.space + location.hash;
    config.args = ["--", `--url=${url}`, ...config.args];
    new Engine(config).startGame({
        onProgress(current, total) {
            if (current > 0 && total > 0 && current < total) {
                progress.max = total;
                progress.value = current;
            } else {
                progress.removeAttribute("value"); // the engine is starting
            }
        },
    }).then(() => { cover.hidden = true; }, failed);
})();
