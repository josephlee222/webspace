# Making spaces in the app

The app has its own voxel editor (0.4.0): a creator starts a space from a template, builds it with block tools, places pieces, tests it on a server and publishes it. Hosts turn creators on in [hosting.md](hosting.md).

**For:** creators using the app's editor, and contributors working on it.

## What the app keeps

Each space a creator makes is a folder in the app's own storage:

```
user://creator/<id>/
  project.json      title, template, when it was made and last saved
  server.json       where it publishes: {origin, id, path, base} (Test and publish)
  source/           a voxel space source (voxel-spaces.md)
    voxspace.json
    voxels/*.vox
user://creator/servers.json   servers this person may publish to
```

The source is the same format a person edits by hand or a generator writes ([voxel-spaces.md](voxel-spaces.md)), so wsd builds it like any other and nothing is lost going between the app, Goxel or MagicaVoxel and `build.py`. The app saves every 10 seconds after a change and on leaving the editor; each file is written whole (a `.part` file renamed over the old one).

A source the kit wrote and the app saves again without changes stays byte for byte: the app keeps `voxspace.json`'s key order and its whole numbers apart from its decimals, writes numbers as Python does, and writes each layer's `.vox` exactly as the kit's `grid_to_vox` would. New cubes past a layer's `bounds` widen them on save. A layer with no cubes is kept out of `layers` (an empty `.vox` is not a valid layer) and parked under `editor.empty_layers` until it has cubes again.

## Start templates

**New space** starts from one of the templates bundled with the app (`client/creator/templates/`, made by `python3 tools/gltfgen/templates.py`), or from one of the person's own. The finished ones work as they are: publish one untouched and people can play it.

| Template | What it is |
| --- | --- |
| Team arena | Game. Red and blue race to a ring in the middle and hold it; the team with more time in it wins |
| Coin rush | Game. An island full of coins, everyone for themselves, first to 20 |
| Obstacle run | Game. Floats, a beam, lava and a tower over a pool, with checkpoints; first to the flag wins |
| Quiz night | Game. A little theatre with the questions on a big screen and a point for each right answer |
| Café | Place. A bar with a menu, a fire, a jukebox and a terrace |
| Gallery | Place. A white museum with frames for your own pictures |
| Neon street | Place. A narrow street on a rainy night with signs, a noodle bar and an empty shop |
| Treasure trail | Place. A walk through a forest, a clue at every stop and a chest at the end |
| Empty lawn, Garden, Island, Indoor room | Blank ground: something to stand on and a light or two |

`templates.json` beside them lists each one's kind, title, line, description, how many people it is for and its **Make it yours** lines; the kit checks that each line points at a piece or a game setting that exists. Finished templates use voxspace.json version 10 (pictures and game rules) and may use the whole 160k triangle budget; blank ground stays under 60k and version 9, so an older server builds it.

Layers follow the editor's defaults: ground (0.25 m cubes, people collide), details (0.125 m, collide), and foliage and plants (walk-through).

To add one: write its recipe as a module in `tools/gltfgen/starters/` with a `card` view, name it in `STARTERS` in `templates.py`, run `templates.py` and then `build.py template-pictures NAME` for its picture (`client/creator/thumbs/NAME.webp`), and give it a play script in `server/internal/creator/testdata/templates/`. `go test ./internal/creator` publishes every template and plays the scripts: whole rounds of the games, and every button, clue and conversation of the places.

### The New space page

`client/screens/new_space/`: games and places as picture tiles, blank ground as chips, and **My templates**, with tabs that show one kind at a time. In a wide window the picked template's details stand beside them; on a phone they open in a sheet. The details say who it is for, how long a round lasts, what to change first, and take the new space's title; without one the space is called after its template. **Create and open the editor** copies the template on a worker thread.

**Save as template**, in a space's menu under My spaces, keeps a copy of the space in `user://creator-templates/<id>/` (`template.json` and `source/`) and lists it under My templates. Spaces made from it stay when it is deleted.

### Make it yours

A space made from a finished template opens with a short list in the corner of the editor: three things to change first. Tapping a line selects its piece, opens the game's set-up or picks the blocks tool. A line ticks itself once that thing has changed, or by hand with its circle; the heading folds the list away and the X puts it away for good. `project.json` keeps the ticks (`done`) and the X (`yours_away`).

Code: `client/creator/creator_templates.gd` (the bundled and the saved ones), `creator_yours.gd` (the list) and `client/screens/creator/creator_yours_panel.gd`. Tests: `test_creator_templates.gd`, `test_new_space_screen.gd`.

## The editor screen

The start page has a **Places | Create** switch under the address. Create lists My spaces (last edited first; each row's menu opens, renames, keeps it as a template or deletes) and **New space**, which opens [the New space page](#the-new-space-page). Creating opens the editor straight away.

The editor (`client/screens/creator/`, drawn over `CreatorStage` in `client/creator/`):

- **Top bar:** back to the start page (it saves first), the title (tap to rename), whether it is saved, Undo and Redo, the triangle budget (the bar is green, amber near 90 % and red past it, the sign beside it says whether anything needs fixing; tap for the Checks sheet with a **Show me** for each problem that has a place) and **Walk here**, which drops your avatar where the camera looks, with the space's colliders, until **Back to the editor**. A bar too narrow for all of them (a phone held upright, a large UI size) keeps Publish and folds the rest into a **More** menu, Walk here first and Undo later; More carries the budget's dot when something is wrong.
- **Rail:** Select, Blocks, Paint, Pieces, Stamps, Game and Layers. Layers shows the layers' inspector or hides it: docked on the right on a desktop, a sheet on a phone. Game shows the game's in its place. Pressing Pieces again (or Stamps before a stamp is chosen) opens its sheet beside the rail, or from the bottom on an upright phone.
- **Action bar** (in place of the tool bar for Select, Pieces and Stamps): Add a piece or choose a stamp, Turn, Raise, Lower, Copy, Paste, Save as a stamp, Delete, Settings (a phone's piece inspector) and Done.
- **Tool bar:** for Blocks the shapes Place, Box, Line, Sphere, Fill and Extrude (one Shape button with a menu on a phone; its names go, then it turns into a column, when the screen is too narrow), the eraser, mirror (off, across X, across Z, through the point the camera turns around) and the pipette; for Paint a brush or replace a colour everywhere in the layer.
- **Grid height** on the right: the plane new cubes sit on when nothing is under the pointer. It moves under the tool bar where the two would meet.
- **Colours** along the bottom: as many as fit, the rest behind More; numbered 1 to 0 on a desktop.
- **Inspector:** the layer (cube size, Solid, Visible, Locked), the colour (hex, how many cubes use it, Solid, Glow or Water, and hue, saturation and brightness) and the list of layers with Add and Delete. Add asks for a name and a cube size (0.125, 0.25, 0.5 or 1 m). Under the layers, **Space** sets the whole space's sky horizon (None, Hills, Trees, City or Megacity, the night skyline of the 0.4.0 Neon City) and its weather (Dry, Drizzle, Rain or Downpour), shown in the editor at once.

Box draws corner to corner, then waits with round handles (drag a corner across, the top one up) until **Place**; Line and Sphere apply when the drag ends. Erasing, painting, Fill and Extrude only touch the selected layer; placing lands against any visible layer's cubes.

| | Touch | Mouse and keys | Gamepad |
| --- | --- | --- | --- |
| Place / use the tool | tap | click | A |
| Paint or draw a shape | hold, then drag | drag | |
| Remove | eraser, then tap | right-click | B |
| Turn the camera | drag | right-drag, Shift+middle-drag | right stick |
| Pan | two fingers | middle-drag | |
| Zoom | pinch | wheel (towards the pointer) | |
| Fly | | W A S D, E up, Q down | left stick, RB up, LB down |
| Take a colour | pipette, then tap | Alt+click or I | X |
| Eraser, mirror | buttons | X, M | Y (mirror) |
| Undo, redo | top bar | Ctrl+Z, Ctrl+Y | D-pad down, up |
| Grid height | the arrows | Page Up, Page Down | RT, LT |
| Next, previous colour | the colours | ], [ or 1 to 0 | D-pad right, left |
| Frame the space | | F | |
| Copy, paste | action bar | Ctrl+C, Ctrl+V (at the pointer) | |
| Delete the selection or piece | action bar | Delete, Backspace | |
| Turn the selection, piece or stamp | action bar | R | |

Every key and button is in Settings > Controls under Creating. The checks run on the open space twice a second at most: no cubes, over or near the triangle budget (160k unless `budget.triangles` in voxspace.json says otherwise), wider than 128 m, and a spawn point missing, inside cubes or floating.

## Select and stamps

**Select** drags out an area on the current layer; the selection reaches as high as the layer's cubes go. Drag inside it to move it, turn it a quarter turn about its middle, raise or lower it a cube, delete it, copy it and paste it at the pointer (the pasted cubes become the selection, ready to move). Each is one undo step. **Save as a stamp** keeps the selection (at most 64 cubes a side) in the app's storage, `user://creator/stamps/<name>.json` (`webspace-stamp/1`: title, cube size, size, palette, glow and water colours, deflated cells), and lists it first in the Stamps sheet under Saved by you.

**Stamps** writes a ready-made model with its bottom middle on the cube under the pointer; a box shows where it goes, R turns it. The 50 built-in stamps (trees, plants and rocks, seats and tables, lamps and fences, crates and things, building parts) come from `python3 tools/gltfgen/stamps.py`, which writes `client/creator/stamps/` (`stamps.json`, one `.vox` each and its picture); `tools/gltfgen/tests/test_stamps.py` keeps them current and the folder under 768 KB. A stamp fits the layer it lands on:

- **Cube size:** a stamp made of 0.25 m cubes is written as twice as many 0.125 m cubes, or half as many 0.5 m ones (a block of the bigger cube is filled when a quarter of its cubes are, with their commonest colour).
- **Colours:** a colour the layer already has (same colour, same kind) is reused; a missing one takes a free slot from colour 255 down, keeping its glow or water; with no slot free it uses the nearest colour.

## Pieces

**Pieces** places the piece library ([pieces.md](pieces.md)) straight into `voxspace.json`'s `pieces` and `spawns`: the sheet lists the templates by category (Arrive and leave, Signs, Light and sound, People, Buttons and doors, Games) with a search; the next tap puts one there, facing the camera. Tap a piece to select it, drag it over the ground to move it; it snaps to 0.25 m and turns in the template's steps. The app carries a copy of the library in `client/creator/pieces/` (not committed: `build.py` copies `server/internal/pieces/library` there before it imports, tests or exports the app), and previews each piece with the same expansion wsd builds with: its models as cubes and letters, panes, lights, portals, NPCs, spawn points, zones and canvases, plus a marker with its category's icon that stays readable from far away.

The piece inspector shows the piece's kind and name (Rename updates every piece that refers to it), Show me, Turn, Copy and Delete, then one control per setting: text and lines, numbers, on or off, a colour (presets or the colour picker), choices, a point or points (tap **Pick** and then the ground), another piece, a spawn point, an avatar, a sound, a picture (a photo from the device or a built-in one), quiz questions (two to four answers, the right one marked) and **When / Then** lines (what happens, from the lines the template allows, and in a game **Only if…** lines before them; lines about a player only where the template has one). Only settings that differ from the template's defaults are saved. Changes to one setting within a moment of each other are one undo step, like typing; cubes and pieces share one undo history.

A **picture** hangs on what you tap: on a wall it lies flat against it with its middle where you tapped, and dragging it moves it along the walls. Anywhere else it stands on the ground. **Choose a photo** opens the device's own picker; the app turns the photo upright, shrinks it to 1,024 pixels on its longer side, leaves out where and when it was taken, and saves it under `source/pictures/` (`client/creator/creator_photos.gd`).

The checks gain piece problems (a missing setting, a reference to a piece that is gone, too many pieces) and count spawn pieces as spawn points.

## Games

**Game** turns the space into a game with rounds ([game-rules.md](game-rules.md)) without writing any code. With no game yet it offers four starts: **Hold the zone** (two teams), **Coin rush**, **Last one standing** and **Start from nothing**. After that:

- **The pill under the world** says the one thing the game still needs, with a button that does it: "Put down a start for Blue", "Rule 2 needs a zone", "Nothing gives points yet". When nothing is missing it says so and offers **Try a round**. A piece that is put down goes into the rule that waits for one.
- **Setup:** the teams with their names and colours, how long a round lasts and how many people it takes, whether rounds start by themselves, who wins, lives, whether wins are kept, and counters. **Turn the game off** takes its set-up and rules out and leaves the pieces.
- **Rules:** each rule as sentences, **When** something happens, **If** something holds, **Then** what happens. Tapping one opens it: every line has a menu of the lines that fit there and its settings. A rule the server would refuse says why on its card and in the Checks sheet.
- **Names over the pieces** show which start is whose and which zone a rule means while the Game tool is in use.

**Try a round** is Test on server with stand-in players: as many as a round needs besides you, two at least and seven at most, who walk between the zones and pick-ups so that one person can see a team game played. They are only ever in a draft, and the next build takes them out.

Everything a game changes is one undo step at a time, in the same history as cubes and pieces. A space without a game stays a version 9 source that older servers build; one with a game is version 10, and Publish says so when the server is too old for it (`GET /api/create/me` answers with the newest version it builds, `voxspace`).

Code: `client/creator/creator_game.gd` (the game's changes), `creator_game_check.gd` (what is wrong and what comes next), `creator_lines.gd` (the lines of `steps.json` as sentences, menus and checks); `client/screens/creator/creator_game_inspector.gd` with `creator_game_setup.gd` and `creator_game_rules.gd`, `creator_steps_editor.gd` (If and Then lines, shared with buttons and pads), `creator_game_pill.gd`, `creator_game_labels.gd`; the stand-ins are `server/internal/room/standins.go`. Tests: `test_creator_game.gd` (with `WSD_BIN`, a real wsd builds each start), `test_creator_game_ui.gd` (an arena made on a phone with taps and menus only).

## Test and publish

A creator publishes to a wsd whose host turned creators on ([hosting.md](hosting.md), "Letting people make spaces"). The host sends an **invite link**, `webspace://host/_invite/<code>`: opening it in the app (or pasting it under Publish, **Add a server**) asks "Make spaces on host?", then signs in with the person's key for that server, redeems the code and keeps the server in `servers.json`. A server whose `[roles] creator` already lists the person's key can be added by its address instead.

**Publish** (the top bar's upload button) opens a sheet:

1. **Where it goes**: a server and an address under its creator prefix (made from the title, such as `/pond-garden`). **Use this address** makes the space there; the project remembers it in `server.json`, and **Change** forgets it (the space stays on the server).
2. **Checks**: the editor's own checks in one line, with **Show checks**; after a build, the server's report: its problems, saved-data warnings (progress visitors saved that the new rules no longer keep), notes, the download and triangle budgets per device tier, and the oldest app the space lets in.
3. **Test on server** (also the flask button on a computer's top bar): saves, uploads the source by hash (the manifest of every file's SHA-256, then only the files the server lacks, so an edit usually sends one `.vox`), builds the draft and opens `https://host/<path>~draft`. The draft is served only to the space's editors: while it is open, every download under that path carries the person's creator token (the core's credential registry, `webspace/core/credentials.hpp`, added by `AssetDownloader.set_credential`). **Back to the editor** returns; leaving the draft any other way forgets the token.
4. **Publish** builds the same way and makes the draft the live revision. With saved-data warnings the button reads **Publish anyway**, and a publish goes ahead only for the warnings the person saw. The sheet then shows the revision and the share link (`webspace://host/<path>`, **Copy link**).
5. **Revisions** lists each revision with when and by whom; **Make live** rolls back to any of them. **Editors** (the space's creator only) adds people by their key, who can then publish it too.
6. **Delete from the server** (the space's creator only, after a confirmation) takes the space offline for everyone. The project stays on the device and can be published again; the server's host can bring the deleted space back for 7 days.

A publish says which revision the project last saw. If someone else published since, the server refuses it and the app asks: **Replace theirs** (publish over it), **Open theirs as a copy** (downloads the live source into a new project, "Pond garden (theirs)", linked to the same space) or **Not now**.

Visitors in the old version see "This space was updated" with **Reload**; the new version opens when they press it, or by itself after 10 seconds, since the old room is closed.

Errors use the server's words where it has them (`ErrorCatalog.creator_text`): no permission, the creator's space limit or build rate, a conflict, a source too big, a busy builder, or a server that can't be reached.

Code: `client/creator/creator_server.gd` (the `/api/create` calls; sign-in signs `webspace-create-v1\n<host>\n<nonce>` with `WebspaceIdentity.sign_text`), `creator_servers.gd`, `creator_upload.gd`, `creator_publisher.gd` (the flow and its state); `client/screens/creator/creator_publish_sheet.gd` with `creator_report_view.gd` and `creator_revisions_view.gd`, `creator_publish_dialogs.gd`; `client/app/app_creator_server.gd` (invite links, the draft and its token). Tests: `test_creator_publish.gd` runs the flow over a fake server and, with `WSD_BIN`, against a real wsd.

## Remixing

A remix is a copy of someone's published space that another person goes on with and publishes as their own. The server keeps who may take one and hands out the copy ([hosting.md](hosting.md), "Remixing" and the `remix` lines of the API); nobody can unless the space's creator says so.

- **Who may remix**, for each space: nobody (the default), people allowed, or anyone. The creator, and the server's host, choose it and answer the requests; editors can't.
- **What a copy holds:** the source of the live revision, the one a visitor plays, so rules and quiz answers are in it. Never the draft, an earlier revision, saved data, or the names of the space's editors.
- **Credits:** the server writes the space it came from as the first entry of `credits` in the copy, with the creator's name when they want it shown, and keeps the entries already there. Past 16 the middle of the line goes, never the first original.
- **Asking:** one open request a space, with up to 200 characters, cleaned like chat. **Not now** lets the person ask again a week later; someone muted in the space can't ask at all.

In the app:

- **Publish** has "Who may remix this" once the space has its address, with **Credit me by name** (on unless turned off), the open requests with **Allow** and **Not now**, and the people allowed, who can be taken off again. Each choice counts at once, without publishing. A number on the Publish button and on the space's card on the start page says how many people ask; the start page asks only the servers of spaces that take requests, at most every five minutes.
- **About this space** (the ⋯ menu, or the panel under the address's lock) tells any visitor who made the space, its version and what it was remixed from. Where its maker allows it, it has **Remix** or **Ask to remix** with a message.
- A remix becomes a new project called "Garden remix" with the space's picture, and opens in the editor. It belongs to no server until its new maker publishes it.
- In a browser there is no editor, so About this space says to open the space in the app.

A zip from a server is not trusted: only the kinds of files a source has are written, inside the project's folder, and one that says it unpacks to more than 256 MB is refused (`client/creator/creator_zip.gd`).

Code: `server/internal/creator/remix.go`, `server/internal/voxbuild/credits.go`; `client/creator/creator_remix.gd` with `client/screens/creator/creator_remix_view.gd` (the maker's part), `client/screens/space_info/` (the visitor's), `client/creator/creator_requests.gd` (the start page's counts). Tests: `remix_test.go` (who gets the source, and that nobody else gets it or the draft), `test_remixing.gd` (both sides, and two people going from asking to a published remix on a real wsd).

## The editor's parts

`CreatorModel` (`client/screens/creator/creator_model.gd`) opens and closes a project and moves the camera. The rest is in three parts the screen and its panels talk to: `project` (`CreatorProject`: source, saving, checks), `layers` (`CreatorLayers`: layers and their colours) and `tools` (`CreatorTools`: the tool, the pointer, pieces, stamps, undo). `CreatorStage` draws the world, with its meshes made on worker threads by `MeshJobs` (`client/runtime/mesh_jobs.gd`), as build canvases do. A piece's preview (`CreatorPieceBuild`) is tested against what wsd builds for every template (`server/internal/pieces/testdata/expected`).

## Editor core

`client/native/core/voxedit.hpp` holds the open space: each layer's cubes in 16-cube bricks that exist only where there are cubes, so a 128 m space stays a few megabytes. Edits (place, box, line, ball or dome, flood fill a flat area, replace a colour, extrude a face, copy, turn, paste and move a selection, with an optional mirror) are one undo step each, or one per drag; undo keeps 200 steps or 64 MB of brick diffs. An edit remeshes only the bricks it touched, on worker threads, with the same greedy mesher and corner shading as the built scene; bricks more than 48 m from the camera draw, eight at a time, from one 2x coarse copy of their 32-cube block (an eighth of the draw calls), and the full bricks come back before the coarse copy goes, so nothing blinks out. Walk here gets its colliders from the kit's own box merging (`auto_boxes`). GDScript reaches it through `WebspaceVoxelWorld` (`read_stamp` and `fit_stamp` read a stamp's `.vox` and scale it to another cube size); `CreatorProjects` and `CreatorSource` (`client/creator/`) keep the folders.

Tests: the Catch2 round trips load `samples/starter`, the templates and a source whose layers cross the `.vox` 256-cube model limit (`python3 tools/gltfgen/voxedit_fixtures.py` writes it), save them and compare every byte.

## See also

- [voxel-spaces.md](voxel-spaces.md): the source format the editor saves
- [pieces.md](pieces.md): signs, doors, NPCs and games the editor places
- [hosting.md](hosting.md): letting people make spaces on your server
