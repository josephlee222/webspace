# The app in a browser

How the web build works, what it leaves to the browser, and how to build and check it.

**For:** contributors.

The web build is the same app as on Windows and phones: Godot's web export with the project's own library compiled to WebAssembly. It needs WebGL 2 and threads, which browsers have had since 2022 (Safari 16.4), and it draws with Godot's Compatibility renderer ([Looking the same as the app](#looking-the-same-as-the-app)).

## Building

```
python tools/build.py web --release
python tools/build.py web-test
```

`web` compiles the library with the pinned Emscripten (downloaded on first use; needs Node.js), exports to `export/web/` and packs the result for wsd (`pip install -r tools/requirements-web.txt`). The Emscripten version must be the one Godot's web templates are made with, because Godot loads the library into its own program. `web-test` builds a wsd with the packed app and plays it in Chromium.

## Serving

wsd carries the app in its own program, so a page and its server are always the same version. `server/internal/webapp` embeds `app/`, which `build.py web` fills with each file in Brotli's best compression and a list, `pack.json`. A wsd built without that step works as before and offers only the installed app.

| Address | Is |
| --- | --- |
| `/_play/plaza` | The page (`webapp/page/`): starts the engine, shows progress, says why a browser can't run it. Never cached |
| `/_play/<build>/<file>` | The app's files. The build is a hash of all of them, so browsers keep them for good |

Everything there has `Cross-Origin-Opener-Policy: same-origin` and `Cross-Origin-Embedder-Policy: require-corp`: browsers give threads only to a page isolated from other sites.

The app and its page talk through `WebPage` (`client/platform/web_page.gd`) and `play.js`. The tab's address and title follow the open space. A page belongs to one server, so the library opens only addresses there (`core::Navigator`, `site`) and `WebPage` takes the tab to any other. A script can't see where a redirect to another server leads, so wsd answers scripts with a `Webspace-Location` header in place of the `[[redirect]]`.

Where wsd gets the app:

| Build | From |
| --- | --- |
| Release archives and images | The same release run, same version |
| Images built from the repository (Coolify) | The `web-app` release, which main's checks replace after every merge. `server/internal/webapp/fetch.sh` |
| Your own | `python tools/build.py web --release` before `build.py server` |

## What the browser does itself

A browser has tabs, an address, Back, bookmarks and its own Share, so the app leaves those out there (`WebPage.hosted()`): the top row is the space's title and ⋯, the menu is short, and settings have no start page, history or backup.

- **Back and Forward** walk through the spaces: each has an entry in the tab's history. Something open over a space (a panel, the menu) puts an entry on top, so Back closes that first. The browser's own shortcuts stay with the browser.
- **Share** opens the device's share sheet where the browser has one, else copies the link. **Full screen** shows where the browser allows it (not on an iPhone).
- **Files** go through the browser's own picker and downloads.
- **Who is visiting?** (route `visit`) covers the first space until it is answered, and the room waits. A code lets the app hand over who to be ([identity.md](identity.md#in-a-browser)).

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

## Looking the same as the app

Godot's Compatibility renderer handles colour differently from the two the app uses, and a space made for the app came out blinding by day and nearly black by night. Five things keep them alike:

- **Mesh colours.** It reads a material's mesh colours as sRGB whatever the material says, and glTF stores them linear. `VertexColours` changes them as a file loads (only in browsers), and the built-in avatars are imported that way for every platform (`avatar/models/srgb_colours.gd`).
- **Our own shaders.** It hands `source_color` values over as stored and expects `ALBEDO` and `EMISSION` back the same way. A shader that multiplies colours includes `runtime/looks/light_space.gdshaderinc` and wraps what comes in with `light_in()` and what goes out with `light_out()`. The sky gets its colours linear from `SpaceSky`, which costs nothing per pixel.
- **The sun.** A light with shadows is drawn on its own and added on the screen, where half the light is far more than half the value. `SunPass` gives the sun the light for which the sum is right. Lamps cast no shadows in browsers for the same reason.
- **See-through cards.** It blends on the screen, the others in light, where a dark card hides much less. `dark_cover()` in the same file makes name tags as dark everywhere, which also makes them readable against a sunny wall in the app.
- **Many of one thing.** A `MultiMesh` needs `use_colors` with white in it, or it is black.

`python tools/build.py looks` renders views of the plaza (day, dusk and night), the farm, a neon street and traffic as the app and as a browser, and fails when they differ in brightness or colour. The pictures side by side are in `build/looks/`.

Browsers have no system fonts. `ui/fonts/Symbols.ttf` has the arrows, shapes and marks that Varela Round lacks, and a test checks the app's own texts against the two. Names and chat in other scripts (Chinese, Japanese, Korean) and emoji have no font there yet.

## Speed

Phones start at Low quality and computers at Medium ([performance.md](performance.md#quality-manager-clientruntimequality_managergd)). Measured in Chromium on a 4-core Linux server, 2026-12-22, on Medium. The time is the page's main thread, without the GPU's work, which that machine does in software:

| Space | Main thread per frame | Draw calls | The app's memory |
| --- | --- | --- | --- |
| Plaza | 8.7 ms | 361 | 219 MB |
| Farm | 12.2 ms | 231 | 183 MB |
| Neon City, arrival | 10.8 ms | 215 | 219 MB |

These frames were slow ones (3 to 10 a second), each with several physics steps, so a faster GPU needs less per frame. A first visit downloads 10.9 MB. Real phones and Safari are not measured yet.

## Checking

`web-test` starts wsd with the plaza and one bot, and follows a shared link in Chromium with software rendering. It presses Play in this browser, says who is visiting, joins, meets the bot, walks and chats. It comes back in a new tab as the same person, goes through a door and back with the browser's buttons, and takes a portal to a second server. Then it answers a code as the app would, and opens a browser without storage. Any error or warning in the console fails it. Pictures and logs go to `export/web-test/`.

It follows the app through `--trace`, a start-up argument that prints the space, the room, where you are, who is there and what is open once a second. That works in any browser's console, on a phone too.

## See also

- [realtime.md](realtime.md): rooms and their protocol
- [identity.md](identity.md): what is lost when a browser keeps nothing
- [performance.md](performance.md): quality levels
