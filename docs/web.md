# The app in a browser

How the web build works, what it leaves to the browser, and how to build and check it.

**For:** contributors.

The web build is the same app as on Windows and phones: Godot's web export with the project's own library compiled to WebAssembly. It needs WebGL 2 and threads, which browsers have had since 2022 (Safari 16.4), and it draws with Godot's Compatibility renderer.

## Building

```
python tools/build.py web --release
python tools/build.py web-test
```

`web` compiles the library with the pinned Emscripten (downloaded on first use; needs Node.js) and exports to `export/web/`. The version must be the one Godot's web templates are made with, because Godot loads the library into its own program. `web-test` opens the export in Chromium.

A page with threads must be isolated from other sites, so the server has to send these with it:

| Header | Value |
| --- | --- |
| `Cross-Origin-Opener-Policy` | `same-origin` |
| `Cross-Origin-Embedder-Policy` | `require-corp` |

## Network

The library asks for files and talks to rooms on threads that wait for the answer. In a browser such a thread never hears about it, since answers come as events and a waiting thread takes none. So the web build has a worker of its own for the network (`web_net.js`), and the app's threads talk to it through shared memory:

| Part | Does |
| --- | --- |
| `transports.hpp` | `make_http_transport()` and `make_ws_transport()`: the one place where the platforms differ. Godot's sockets everywhere else |
| `platform/web_transports.cpp` | The two transports for browsers |
| `platform/web_channel.cpp` | A channel for each request and socket: its state and a byte ring each way. New work goes through one inbox |
| `platform/web_net.js` | The worker: `fetch` and `WebSocket`. Built into the library as text |

Nothing passes through the page's main thread after the start, so a slow frame delays no message. A few things follow from the browser doing the requests:

- Redirects are followed by the browser. The app gets the address it ended at and applies its own rules to it.
- The browser undoes gzip, sets `User-Agent` and `Host`, and sends no cookies.
- Files are cached twice: in memory by the app (128 MB), and by the browser, which is what makes the next visit quick.

`HTTPRequest` nodes are made with `Platform.http_request()`, which leaves out the thread in a browser.

## Saving

Godot keeps `user://` in memory and copies it to IndexedDB. `WebStorage` asks for that copy in the cases Godot misses, and repeats it every ten seconds, which writes only what changed. The library writes its own file (history and bookmarks) on the main thread here, because a copy fails when a file changes under it. It also asks the browser not to clear the site's storage (not in Firefox, which would put the question to the person).

A browser that keeps nothing, such as some private windows, gets a notice in the first space, and Settings > Identity says so in place of the backup reminder.

## Checking

`web-test` starts wsd with the plaza and one bot, and opens the page in Chromium with software rendering. It joins, meets the bot, walks and chats, comes back in a new tab as the same person, and opens a browser without storage. Any error or warning in the console fails it. Pictures and logs go to `export/web-test/`.

It follows the app through `--trace`, a start-up argument that prints the space, the room, where you are and who is there once a second. That works in any browser's console, on a phone too.

## See also

- [realtime.md](realtime.md): rooms and their protocol
- [identity.md](identity.md): what is lost when a browser keeps nothing
- [performance.md](performance.md): quality levels
