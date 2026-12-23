# Old and new versions together

What still works when the app, the server and a space are on different versions, and how CI checks it.

**For:** hosts deciding when to upgrade wsd, and contributors changing the protocol or a file format.

Apps update on each phone when its owner gets round to it, and servers when their host does. So every version of the app has to work with servers and spaces that are older or newer than itself.

## What works where

| | wsd 0.3.0 | wsd 0.3.1 | wsd 0.4.0 |
| --- | --- | --- | --- |
| **0.3.0 app** | Everything | Everything but the 0.3.1 pane additions: steppers are left out (Buy buys one), pinned rows scroll with the rest (below) | As on wsd 0.3.1, and the 0.4.0 rows below for 0.3.1 apps |
| **0.3.1 app** | Everything, except spaces whose rules use `number(x, fallback)` (the 0.3.1 farm), which that server runs with their logic off | Everything | The plaza, gallery, quiz, farm and editor-made spaces whose pieces ask for 0.3.0 or less. Seats, neon spill and the editor's look are not drawn. The Build Yard and Picnic Park open to look at, but their rooms turn the app away (`min_app` 0.4.0, "Update to join"). Neon City says "Needs a newer app" (`minClient` 0.4.0, below) |
| **0.4.0 app** | As on wsd 0.3.1 | The plaza and the quiz with their logic. Spaces whose rules use 0.4.0 features (procs, canvases, pieces' `include`: the farm, the yard, Picnic Park, editor-made spaces) run with their logic off, and the app says "Interactive parts are off on this server". No creator publishing | Everything |

0.1 and 0.2 apps and servers: what [0.2.0](releases/0.2.0.md) and [0.3.0](releases/0.3.0.md) said still holds. CI checks only the last release (below), so 0.3.0 is no longer checked from 0.4.0 on.

## Neon City and older apps

Neon City's districts stream in rings that cover each other (0.4.0): near tiles, coarser mid tiles in their place farther out, and far tiles always. An app before 0.4.0 knows chunks but not rings, so it would load every ring near it at once, on top of each other, and nothing farther away. The city's manifest says `"minClient": "0.4.0"`, so older apps say "Needs a newer app" instead of opening a broken city. A space with districts should do the same.

## Game spaces and older apps

A space can name the oldest app it works with: `"min_app": "0.3.0"` in `logic.json` ([games.md](games.md#older-apps)). wsd 0.3 reads the version from the app's Hello and turns older apps away at join with a kick: "this space needs app 0.3.0 or newer: please update the app". From 0.3.0 on the message also names the app's own version ("… or newer (you have 0.3.0) …"). wsd then leaves the socket open for up to two seconds so the app can read the kick and close it: closing at once could lose the kick, and the app showed "connection lost" and tried again.

- **0.3 apps** show an "Update to join" card for it.
- **0.2 apps** don't know this reason. They show their "You were removed" card (the owner of the space removed you from the room, keep exploring or go to the start page) with the server's message under Details, and the status line reads "Room: kicked this space needs app 0.3.0 or newer…". They can still walk around the space on their own. (Checked by the 0.3.0 compatibility run; 0.2 apps are no longer checked.)
- Tools that name no version (`loadbot`) are let in.

## 0.3.1 panes on 0.3.0 apps

0.3.1 adds the pane `stepper` block and `{{input.x}}` bindings ([panes.md](panes.md#steppers)). A 0.3.0 app leaves the stepper out and fills `{{input.x}}` with "–", so its buttons still work: rules read the amount with `number(event.value, 1)` and get 1. The farm's shop is built that way: on a 0.3.0 app each Buy buys one seed. `pin: "bottom"` is ignored there (the row scrolls with the rest), and 0.3.0 apps don't send `close` when a personal pane is closed, so on those apps a closed plot or field sheet waits behind the reopen button until a rule hides it (planting, claiming). The farm keeps `min_app` 0.3.0.

wsd 0.3.0 runs 0.3.1 rules only if they avoid `number(x, fallback)`, which it refuses ("number() takes 1 argument"); `wsd validate` from 0.3.0 lists the stepper blocks it can't read.

## Logic needs a matching wsd

wsd 0.1 knows nothing of logic: it serves the `logic/` folder like any other, answers included. Never put a space with logic on it.

wsd 0.2 refuses a `logic.json` or `rules.json` with keys it doesn't know (NPCs, `nav`, prop sets, `hud`, `min_app`, a pane's `style`, `time_zone`, saved variables). It still serves the space, but logs "logic off: its files have problems" and runs its rooms without logic. The plaza (Pip the greeter) and the farm use them, so update wsd before you update the samples. The quiz's logic still runs on wsd 0.2: only its pane documents use new layout fields (`align`, `gap`), which wsd 0.2 doesn't check when it serves and the 0.3 app draws. `wsd validate` from 0.2 lists everything it can't read, pane fields included.

The `logic/` folder stays private on every wsd from 0.2 on. Saved data (`[store]`) is new in 0.3: on wsd 0.2 a space's saved variables are plain variables that start over with each room.

## How the versions meet

- **Rooms.** The app's Hello travels in an envelope marked protocol 2 and names its own version in `Hello.protocol` (4 for 0.3 apps). The Welcome answers the version the room speaks. wsd 0.3 sends NPCs, prop sets and portal states only to apps that said 4, and the rest of the logic to apps that said 3 ([realtime.md](realtime.md)).
- **App versions.** `Hello.client_version` names the app's version and platform, such as "0.3.0 (Android)". `min_app` reads it, and the app compares a manifest's `minClient` with the same version. Apps before 0.3.0 always said 0.1.0 (a fixed placeholder in the native build), so both can only tell "before 0.3.0" from 0.3.0 and later: a `minClient` of 0.2.0 turns 0.2 apps away too. From 0.3.0 the version comes from the `VERSION` file.
- **Avatars.** The app uploads an imported avatar only when the session answer names an `avatars` folder, which only wsd with `[avatars]` does. Otherwise it keeps the built-in avatar for others ([avatars.md](avatars.md)).
- **Room tokens.** wsd 0.2 and later say `"room_auth": "subprotocol"` in the session answer, and the app then sends the token in the socket's `Sec-WebSocket-Protocol` header.
- **Moderation and reports** (0.3) are plain HTTP calls (`/api/roles`, `/api/moderate`, `/api/report`). On wsd 0.2 they answer 404: nobody there has a role, so the app shows no moderator buttons, and a report can't be sent.
- **glTF.** The new extensions and extras (`WS_material`, `WS_pane`, lights, `ws:portal_style`) are never listed in `extensionsRequired`, so older importers skip them.
- **Neon** (0.4.0). Neon and hologram materials keep an ordinary emissive glTF material underneath, so apps before 0.4.0 show plain glow, with no animation and no baked spill.
- **Source format.** `voxspace.json` versions 1 to 10 all still build ([voxel-spaces.md](voxel-spaces.md)). wsd 0.4 builds up to version 9, so sources keep saying 9 until they use something newer; `GET /api/create/me` tells the app the newest version a server builds (`voxspace`).
- **Games** (0.5.0). A space with a `game`, a zone, a pick-up, a hazard or a checkpoint asks for app 0.5.0 ([game-rules.md](game-rules.md)); older apps are turned away with a message to update.

## The compatibility run

```
python tools/build.py compat [--old 0.3.1] [--only old-app|old-server]
```

It packs the current samples, as the hosted servers serve them, and checks both directions:

It also writes a space as the editor makes it, with only pieces older apps know (a button and door, a sign board and a coin hunt: [`tools/compat/made_space.py`](../tools/compat/made_space.py)), builds it with wsd and serves it as `/made`.

- **old-app**: builds the 0.3.1 app from its tag in `build/compat/v0.3.1/` and runs [`tools/compat/test_compat_old_app.gd`](../tools/compat/test_compat_old_app.gd) there, against the new wsd. Three new load bots with shared avatars stay in the plaza meanwhile, pressing the notice board. The old app opens every sample, follows the gallery and quiz portals, walks through the plaza's styled gallery gate, joins the plaza room, sees the bots and their shared avatars, and two old apps see each other's picks. They chat, get a line the admin page sends to everyone, and stay joined while the bots press and Pip walks about. It joins the farm (its `min_app` is 0.3.0; its rules are on 0.4.0 procs, which only the server reads), sets the carrot stepper in Mabel's shop to 2 and buys two seeds for their price. It joins `/made` and its coin hunt counts a coin. Last it walks up to the Build Yard and Picnic Park, whose `min_app` is 0.4.0: each opens to look at, and its room turns the app away (`app_too_old`, "Update to join").
- **old-server**: builds wsd 0.3.1 from its tag and runs [`client/tests/test_compat_old_server.gd`](../client/tests/test_compat_old_server.gd) against it. The new app opens every sample and joins the plaza room on protocol 4. The avatar upload is skipped (`unsupported`, no `[avatars]`) and chat works. The plaza's logic runs there: its state arrives, the notice board takes a press and Pip can be talked to. The quiz's logic runs too. The farm's logic is off on that server (procs are new in 0.4.0), and the app says "Interactive parts are off on this server" instead of sending presses. So is the logic of the Build Yard, Picnic Park and `/made` (canvases and pieces are new).

CI runs it in the `client` workflow's "Compatibility with the last release" job. It runs when the protocol, server, runtime, avatars or samples change, and every night. The server and bot logs are uploaded as `compat-logs`. The first build of the old app takes several minutes; after that its own compiler cache (`compat`) makes it quick.

`COMPAT_OLD` in `tools/build.py` names the old release: the last one published (0.3.1 while 0.4.0 is built). Move it on after each release, and rewrite the two tests for what that release can do.

## See also

- [releasing.md](releasing.md): how versions are numbered and published
- [protocol.md](protocol.md#versioning): the version fields clients and servers exchange
- [realtime.md](realtime.md): the room protocol and its versions
