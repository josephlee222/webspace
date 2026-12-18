# Old and new versions together

What still works when the app, the server and a space are on different versions, and how CI checks it.

**For:** hosts deciding when to upgrade wsd, and contributors changing the protocol or a file format.

Apps update on each phone when its owner gets round to it, and servers when their host does. So every version of the app has to work with servers and spaces that are older or newer than itself.

## What works where

| | v0.1 server (wsd 0.1.x) | v0.2 server (wsd 0.2.x) |
| --- | --- | --- |
| **v0.1 app** | Everything in v0.1 | Rooms, chat and presence work. People with imported avatars wear the default built-in avatar. Space logic and panes are not shown: buttons do nothing and notice boards stay blank. |
| **v0.2 app** | Spaces open with the new sky, water and lights. Rooms, chat and presence work. Your imported avatar shows only on your own screen, and others see the default built-in avatar, because wsd 0.1 drops avatar picks. Interactive parts say "Interactive parts are off on this server". | Everything |

New spaces open in a v0.1 app, with differences:

- **Sky.** The default sky, without clouds, horizon or day cycle.
- **Water.** Drawn still, with its plain colours.
- **Lamps.** Always on, and about 12 times too bright. Godot imports a glTF light's intensity (candela) as its energy unchanged. The v0.2 app divides by 4π and switches `night_only` lamps by the sky clock; v0.1 did neither.

v0.1 spaces open unchanged in the v0.2 app. Every key that v0.2 adds to `space.json` is optional, and no key that v0.1 knew changed its type. A v0.1 app refuses a whole manifest when a key it knows has the wrong type, which is why the new sky settings live in `environment.skybox` and not in `environment.sky`.

## Spaces with logic need wsd 0.2

A v0.1 wsd does not know that `logic/` is private. It serves the folder like any other files, so anyone could read the quiz answers at `/quiz/logic/questions.json`. Update the server before you add `logic.json` and a `logic/` folder to a space. wsd 0.2 answers 404 for that folder whatever the spelling ([hosting.md](hosting.md#space-logic)).

## How the versions meet

- **Rooms.** The app's Hello travels in an envelope marked protocol 2 and names its own version in `Hello.protocol`. The Welcome answers the version the room speaks. A v0.1 server leaves that field empty, which means 2. wsd 0.2 sends logic messages only to apps that said 3 ([realtime.md](realtime.md)).
- **Avatars.** The app uploads an imported avatar only when the session answer names an `avatars` folder, which only wsd 0.2 with `[avatars]` does. Otherwise it keeps the built-in avatar for others ([avatars.md](avatars.md)). A v0.1 app that meets a `sha256:` avatar draws its default model.
- **Room tokens.** wsd 0.2 says `"room_auth": "subprotocol"` in the session answer, and the v0.2 app then sends the token in the socket's `Sec-WebSocket-Protocol` header. Without it (wsd 0.1) the app puts the token in the address, and wsd 0.2 still takes it there from v0.1 apps.
- **Built-in picks.** wsd 0.1 dropped `builtin:` avatar names, so everyone looked like the default model. wsd 0.2 passes them on, and v0.1 apps in its rooms now see each other's picks too.
- **glTF.** The new extensions (`WS_material`, `WS_pane`, lights) are never listed in `extensionsRequired`, so older importers skip them.
- **Source format.** `voxspace.json` versions 1 to 4 all still build ([voxel-spaces.md](voxel-spaces.md)).

## The compatibility run

```
python tools/build.py compat [--old 0.1.6] [--only old-app|old-server]
```

It packs the current samples, as the hosted servers serve them, and checks both directions:

- **old-app**: builds the v0.1.6 app from its tag in `build/compat/v0.1.6/` and runs [`tools/compat/test_compat_old_app.gd`](../tools/compat/test_compat_old_app.gd) there, against the new wsd. Three v0.2 load bots with shared avatars stay in the plaza meanwhile, pressing the notice board. The old app opens every sample, follows the gallery and quiz portals, joins the plaza room, sees the bots with its default avatar and two old apps see each other's picks. They chat and stay joined while the bots press.
- **old-server**: builds wsd 0.1.6 from its tag and runs [`client/tests/test_compat_old_server.gd`](../client/tests/test_compat_old_server.gd) against it. The new app opens every sample and joins the quiz room on protocol 2. The avatar upload is skipped (`unsupported`), chat works, and the quiz's logic reports "off on this server" instead of sending presses.

CI runs it in the `client` workflow's "Compatibility with the last v0.1 release" job. It runs when the protocol, server, runtime, avatars or samples change, and every night. The server and bot logs are uploaded as `compat-logs`. The first build of the old app takes several minutes; after that its own compiler cache (`compat`) makes it quick.

`COMPAT_OLD` in `tools/build.py` names the old release. It is 0.1.6, the newest release before v0.2 and what phones run until 0.2.0 ships. Once 0.2.0 is out, the next minor release should check against it.

## See also

- [releasing.md](releasing.md): how versions are numbered and published
- [protocol.md](protocol.md#versioning): the version fields clients and servers exchange
- [realtime.md](realtime.md): the room protocol and its versions
