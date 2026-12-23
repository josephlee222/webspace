# docs

Guides for making and hosting spaces, and how the app and server work inside. New here? Start with [getting-started.md](getting-started.md) (host a space in about 10 minutes), then [voxel-spaces.md](voxel-spaces.md) (make one: voxel spaces are the default).

## Make spaces

| Page | Covers |
| --- | --- |
| [getting-started.md](getting-started.md) | Install wsd, publish a space, open it from a phone |
| [voxel-spaces.md](voxel-spaces.md) | Voxel spaces (the default): `new-space`, editing `.vox` layers, the `voxspace.json` format, the voxel kit |
| [authoring.md](authoring.md) | Other styles, by hand (Blender to space): scale, colliders, spawn points, portals, space.json, packing |
| [sky.md](sky.md) | Skies: presets, clouds, horizons, the day cycle on the room's clock, images and cubemaps |
| [logic.md](logic.md) | Space logic: logic.json, logic/rules.json, events, expressions, actions, limits, `wsd logic test` ([schemas/](schemas/) for editors) |
| [npcs.md](npcs.md) | NPCs: characters in logic.json that rules walk, turn and voice; nav graphs (`"nav": "auto"`) |
| [games.md](games.md) | Making a game space: prop sets, saved progress, HUD stats, list panes, `min_app`, a worked example |
| [game-rules.md](game-rules.md) | Games with rounds: teams, a clock, points, lives, winners, and When / If / Then rules |
| [creating.md](creating.md) | Making spaces in the app: the creator's local spaces, start templates, the editor core |
| [pieces.md](pieces.md) | The piece library: ready-made signs, doors, lamps, NPCs and games a voxel source lists by name, When/Then steps, writing a new piece ([schemas/piece.schema.json](schemas/piece.schema.json)) |
| [building.md](building.md) | Building on canvases in the app: the build view, tools, touch, keys and gamepad |
| [panes.md](panes.md) | 2D panes: pane nodes, `webspace-pane/1` documents, bindings, personal panes, how the app shows them |
| [portals.md](portals.md) | Portals and links between spaces, deep links |
| [avatars.md](avatars.md) | Importing your own avatar: VRM and glTF files, the phone budget, how built-in clips reach any rig, sharing |
| [packing.md](packing.md) | Packing spaces with meshopt and KTX2 |

## Host

| Page | Covers |
| --- | --- |
| [hosting.md](hosting.md) | HTTPS (built-in ACME, certificate files, reverse proxies), the admin page, what wsd serves, limits and bans |
| [compatibility.md](compatibility.md) | Old and new apps, servers and spaces together; the compatibility run (`build.py compat`) |
| [releasing.md](releasing.md) | Versions, tags, release files, signing secrets ([releases/](releases/): notes for each version) |

## How it works

| Page | Covers |
| --- | --- |
| [protocol.md](protocol.md) | Addresses, manifest discovery, scenes, shared avatars, crash reports, versioning |
| [realtime.md](realtime.md) | Sessions, rooms and the realtime protocol |
| [identity.md](identity.md) | Your identity: the root key, per-server keys, the recovery phrase, `.wsid` backup files |
| [performance.md](performance.md) | Chunk streaming, quality scaling, avatar LOD, shader baking, sky, water, panes |
| [ui.md](ui.md) | The recipe every piece of UI follows, and the checks that enforce it |
| [ui-kit.md](ui-kit.md) | Theme, icons, kit controls, overlays, focus, accessibility, motion |
| [ui-screens.md](ui-screens.md) | Places, start page, tabs, phone layout and HUD, build view, settings, errors, desktop, debug menu |
| [web.md](web.md) | The app in a browser: building it, its network worker, saving, the Chromium check |
| [android-testing.md](android-testing.md) | Android checks in CI and the phone checklist before a release |

Build commands are in [tools/README.md](../tools/README.md); pinned versions in [VERSIONS.md](../VERSIONS.md).

## Writing a page

Every page follows one shape, and `python tools/build.py docs` (run by CI) checks it:

```
# Title

One line: what this page covers.

**For:** who reads it.

## Sections, in reading order

## See also

- [page.md](page.md): why you would read it next
```

- Say what is true now. Plan tags (milestones, bundle names) stay in the plan documents, not in titles or headings.
- Name build steps as `python tools/build.py <command>`; the check fails on a command that does not exist.
- A new page goes on this index, in its group. The check fails on a page that is not listed, a broken relative link or `#anchor`, or a pinned version missing from VERSIONS.md.
