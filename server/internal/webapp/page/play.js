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

    globalThis.webspacePage = {
        // The space now open, so that a reload, a bookmark or a copied address
        // is the one on screen.
        show(address, title) {
            const at = new URL(address);
            if (at.origin === location.origin) {
                history.replaceState(history.state, "", start.play + at.pathname + at.search + at.hash);
            }
            document.title = title ? `${title} · 3D Webspace` : "3D Webspace";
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
