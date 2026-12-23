# Making a voxel space

Voxel spaces are the default way to make a space: everything is built from small cubes on a grid, with one colour per cube. They look consistent, stay within the phone budget without hand optimising, and need no 3D modelling skills. The samples (plaza, gallery, starter) are voxel spaces.

**For:** space makers: no 3D modelling skills needed.

Other styles (any glTF scene, for example from Blender) still work but are a manual setup: see [authoring.md](authoring.md).

## Start one

```
python tools/build.py new-space spaces/garden --title "Garden"
```

This writes a **voxel space source** and builds it:

```
spaces/garden/
  voxspace.json      what the space holds (layers, spawns, portals, cameras, manifest)
  voxels/world.vox   the cubes of each layer, in MagicaVoxel format
  voxels/foliage.vox
  scene.glb          built: what wsd serves (not committed, .gitignore)
  space.json         built: the manifest wsd serves
  thumbnail.png      optional: the space's picture (build.py shots --thumbnails
                     saves the first camera's view); space.json lists it
```

The starter is a 32 m lawn inside a low wall, with a path, a paved square with a lamp and benches, a pond, a tree and a stage with two steps (`--size 16..128` changes the lawn, `--voxel` the cube size). Look at it with `python tools/build.py shots spaces/garden`, serve it with `cd server && go run ./cmd/wsd serve --dir ../spaces`, and open `localhost:8080/garden` in the app.

## Edit it

Three ways, which mix freely:

- **In the app.** Create on the start page opens the space editor: build with cubes and pieces, try it out, then test and publish it on a server ([creating.md](creating.md)). It reads and writes this same source, so a folder made here opens there and the other way round.
- **In a voxel editor.** Open `voxels/*.vox` in any editor that reads MagicaVoxel files: [Goxel](https://goxel.xyz) (open source), MagicaVoxel or Avoyd. Add, remove and recolour cubes, save, then `python tools/build.py space spaces/garden`. Keep models unrotated (the build refuses rotated or mirrored models) and keep the cubes inside the layer's `bounds`, or widen them.
- **In code.** Write a `generate.py` with the voxel kit (below), like `samples/plaza` and `samples/gallery`. A generator can save its result as a source with `--export-voxspace DIR`, which an editor can then open.

`voxspace.json` holds everything that is not cubes; edit it by hand (it is short) or in the app's editor.

**An example: Picnic Park** ([samples/picnic](../samples/picnic/)). A park made only from the editor's pieces, all 19 kinds: a portal home, seats at picnic tables, a bell that opens a pantry door for 8 seconds, an acorn hunt with a board, a running loop, a quiz board, vegetable plots, a sandbox bench, a stage pad with a spotlight and a guide who walks you to the pond. Its folder is only `voxspace.json` and three `.vox` layers; `wsd build` turns the pieces into the logic, panes, sets and sounds, and works out the app version it needs. A piece in `voxspace.json` looks like this:

```json
{
  "kind": "button",
  "name": "bell",
  "position": [10.25, 0.0, 6.25],
  "yaw": 270.0,
  "settings": {
    "prompt": "Ring for lemonade",
    "colour": "#f2c84b",
    "press": [
      {"do": "sound", "sound": "chime"},
      {"do": "toast", "text": "Lemonade's up! The pantry is open."},
      {"do": "open_door", "door": "pantry"},
      {"do": "start_timer", "seconds": 8}
    ],
    "timer_ends": [{"do": "close_door", "door": "pantry"}]
  }
}
```

## Rules of thumb

- **Cube size**: 0.25 m outdoors, 0.125 m indoors and for small props, 0.5 m for foliage. People are about 1.7 m tall and step up 0.35 m, so a 0.25 m ledge is a step and 0.5 m is a wall to climb.
- **Ground**: give the ground at least one layer of cubes under y = 0; people stand on y = 0.
- **Layers**: one layer per cube size, and separate layers for things people walk through (leaves). Each layer is meshed into 16 m chunks with baked corner shading; the build refuses a chunk over 40 000 triangles. Neighbouring faces of one colour become one where the shading allows: in both directions on open surfaces, and along a kerb, a wall's foot or a shore.
- **Colours**: a layer's palette has up to 255 colours. Colour numbers listed under `materials` glow (`glow`, lamps and windows) or are see-through water (`water`, people wade through it).
- **Water**: water is animated in the app: ripples, foam where it meets a solid cube at its level, side faces scroll down like falling water, and a colour can flow (`"flow": [x, z]`, metres a second). Water deeper than 0.4 m slows people down; under the surface the view takes the water's colour.
- **Lights**: a glow colour with `"light"` puts a point light on each cluster of its cubes (lamp heads, lanterns); `lights[]` adds point and spot lights by hand. Phones light a mesh with at most 8 point and 8 spot lights, so the build refuses a chunk more lights reach (shorten `range`, or use fewer), and at most 2 lights may cast shadows. `night_only` lights come on after dusk with a timed sky ([sky.md](sky.md)).
- **Neon** (version 9): a glow colour can be a neon sign. `strength` (0.2 to 4) sets how bright it glows, `spill` (a radius in metres, 0.25 to 8, or `{"radius", "strength"}`) bakes its coloured light onto nearby cubes (no light, so no cost on phones), `anim` (`blink`, `pulse`, `scroll` or `flicker`, or `{"kind", "speed", "phase"}`) animates it, and `holo: true` makes it a see-through hologram. Blink and flicker stay at or under 3 flashes a second, and Reduce motion holds every sign steady. Spill reaches cubes of every layer shown at the same distances (`visible_from`, `visible_until`), not props. Apps before 0.4.0 draw neon as plain glow without spill.
- **Budget**: `budget.triangles` (default 160 000) is checked on every build; `wsd validate` checks the phone limits too ([authoring.md](authoring.md#1-build-the-scene)).

## voxspace.json (format version 10)

Version 10 comes with 0.5.0 (`game`, round zones, sets to walk into). Version 9 came with 0.4.0 (neon, seats, canvases, pieces, districts, traffic). A new field bumps the version, and older files keep building. Keep `"version": 9` while you use nothing from 10, so servers with wsd 0.4 build your space too; the kit does the same.

```json
{
  "format": "webspace-voxspace",
  "version": 9,
  "manifest": { "title": "Garden", "spawn": "start", "environment": { "sun": { "yaw": 35, "elevation": 55 } } },
  "budget": { "triangles": 60000 },
  "layers": [
    {
      "name": "world",
      "file": "voxels/world.vox",
      "voxel": 0.25,
      "bounds": { "lo": [-17.0, -0.5, -17.0], "hi": [17.0, 6.0, 17.0] },
      "materials": {
        "glow": [15, { "index": 16, "light": { "range": 6, "night_only": true } }],
        "water": [{ "index": 14, "flow": [0.0, -1.5] }]
      },
      "collide": "auto"
    }
  ],
  "lights": [ { "name": "stage", "type": "spot", "position": [0, 4, -6], "yaw": 0, "pitch": -60, "angle": 30, "range": 8, "shadow": true } ],
  "colliders": [ { "name": "rail", "box": { "center": [0, 0.5, 4], "size": [6, 1, 0.2] }, "yaw": 0 } ],
  "spawns": [ { "name": "start", "title": "Start", "position": [0.0, 0.0, 14.0], "yaw": 0 } ],
  "portals": [ { "name": "to_plaza", "uri": "../plaza#lobby", "title": "Plaza", "position": [0, 0, -15], "yaw": 0,
                 "style": { "frame": "gate", "surface": "shimmer", "color": "#7cc25d", "arrive": "ring" } } ],
  "views": [ { "name": "start", "eye": [0.0, 1.7, 14.0], "target": [0.0, 1.2, 0.0], "fov": 60.0 } ],
  "props": [ { "name": "Button", "file": "props/Button.vox", "voxel": 0.125, "bounds": { "lo": [-0.25, 0, -0.25], "hi": [0.25, 0.25, 0.25] }, "position": [2, 1.25, 6.5], "collide": "none" } ],
  "zones": [ { "name": "pad", "box": { "lo": [-1, 0, -1], "hi": [1, 2, 1] } } ],
  "interactables": [ { "name": "press", "position": [2, 1.3, 6.5], "range": 2.5, "prompt": "Switch the fountain", "nodes": ["Button"] } ],
  "panes": [ { "name": "board", "position": [0, 1.75, -5.9], "size": [2, 1], "yaw": 0 } ],
  "logic": { "things": { "button": { "nodes": ["Button"] } }, "panes": { "board": { "document": "panes/board.json", "visible": true } },
             "sounds": { "click": { "file": "sounds/click.wav" } },
             "hud": [ { "icon": "coins", "label": "coins", "value": "me.coins" } ], "min_app": "0.3.0" },
  "npcs": [ { "name": "greeter", "title": "Pip", "avatar": "builtin:bo", "position": [2, 0, 12], "yaw": 180,
              "prompt": "Talk", "notice": 4, "look_at_players": true } ],
  "nav": "auto",
  "sets": [ { "name": "plots", "grid": { "at": [-6, 0, 4], "columns": 6, "rows": 4, "step": [2, 2] },
              "models": [ { "name": "soil", "file": "sets/plots/soil.vox", "voxel": 0.125, "bounds": { "lo": [-0.75, 0, -0.75], "hi": [0.75, 0.25, 0.75] } } ],
              "initial": "soil", "prompts": { "soil": "Plant" }, "range": 1.5 } ],
  "canvases": [ { "name": "bench", "position": [-3, 0.8, 8], "size": [16, 12, 16], "voxel": 0.125,
                  "palette": ["#d94f3d", "#f2c14e", "#4f9d69", "#3d6fd9", "#f4f1ea"], "builders": "everyone", "prompt": "Build" } ]
}
```

Positions are metres: +Y up, -Z forward (north). Yaw is degrees; 0 faces -Z.

| Field | Meaning |
| --- | --- |
| `format`, `version` | Always `"webspace-voxspace"` and `10`. wsd still reads version 9 (no `game`, `pictures`, `credits`, `logic.game`, `zones[].round`, `sets[].touch`, `sets[].spin`), 8 (also no neon, `canvases`, `pieces`, `editor`, `props[].stamp`, `logic.palettes`, and at most 3 HUD stats without `timer` or `if`), 7 (also no `edges`), 6 (no `sets`, `logic.hud`, `logic.min_app`), 5 (also no `npcs`, `nav`), 4 (also no `portals[].style`), 3 (no `panes`), 2 (also no `props`, `zones`, `interactables`, `logic`) and 1 (also no `lights`, plain colour numbers in `materials`), and refuses versions it does not know. From version 4 a top-level key the kit does not know is refused (a typo never goes unnoticed) |
| `manifest` | Copied into `space.json` (everything but `format` and `scene`): `title`, `description`, `spawn`, `environment` (sky colours, sun, ambient, fog, edges, and the drawn sky `skybox`, see [sky.md](sky.md); new spaces start with the `pastel` preset and `hills`), `realtime` |
| `budget.triangles` | Most triangles the built scene may have (default 160 000) |
| `materials` | Optional: the look of the material kinds (`voxel`, `water`, `glow`), as in `defaultMaterials` (`server/internal/voxbuild/mesh.go`) |
| `layers[]` | Cube layers, drawn in order |
| `layers[].name` | Node name in the scene: letters, digits, `_ . + -` |
| `layers[].file` | The `.vox` file, a path inside the folder |
| `layers[].voxel` | Cube size in metres |
| `layers[].bounds` | `lo` and `hi` corners in metres: the build area. The bottom faces of the lowest row are never drawn (ground) |
| `layers[].origin` | Optional, default `[0, 0, 0]`: where the file's world point (0, 0, 0) lies in the space |
| `layers[].materials` | `glow` and `water` colours (1 to 255); every other colour is a solid cube. An entry is a colour number, or an object with `index` and, for water, `flow` (`[x, z]` in metres a second), for glow, `light` (`true`, or the light fields below except `name`, `type`, `position`, `yaw`, `pitch`, `angle`) and (version 9) the neon fields `strength`, `spill`, `anim`, `holo` (see Neon above) |
| `layers[].collide` | `"auto"`: box colliders made from the layer's solid cubes (water excluded), at most 2 000 boxes; `"none"`: walk-through, or colliders listed by hand |
| `layers[].visible_from`, `visible_until` | Optional distances in metres: show the layer only that far (pair a detailed layer with a coarse copy for far away) |
| `layers[].chunk` | Optional mesh chunk size in metres (default 16) |
| `lights[]` | Lights by hand: `name`, `position`, `type` (`point` or `spot`), `color` (`#rrggbb`), `energy` (0 to 16, 1 is a bright lamp), `range` (m), `flicker` (0 to 1, like a flame), `pulse` (seconds a breath), `night_only`, `shadow` (spots only, at most 2 a space, High quality only); spots also `yaw`, `pitch` (degrees, -90 straight down) and `angle` (half the cone, degrees) |
| `colliders[]` | Hand-made colliders: one of `box` (`center`, `size`, plus `yaw`), `cylinder` (`base`, `radius`, `height`), `sphere` (`center`, `radius`), `hull` (`center`, 6 `points` of a wedge, plus `yaw`) |
| `spawns[]` | Spawn points: `name`, `title`, `position`, `yaw`. The first is the default unless `manifest.spawn` names another |
| `seats[]` | (version 9) Places to sit ([Seats](#seats)): `name`, `position` (the middle of the seat's top), `yaw` (the way the sitter faces; 0 looks towards -Z, like a spawn), `height` (metres from the top down to the floor, 0.1 to 2, default 0.45) |
| `portals[]` | Links ([portals.md](portals.md)): `name`, `uri`, `position`, `yaw` (the front faces +Z after yaw), `title`, `size`, `style` (frame, surface, particles, label, arrive: [portals.md](portals.md#styles); version 5) |
| `views[]` | Cameras for `build.py shots`: `name`, `eye`, `target`, `fov` |
| `props[]` | Small models that are their own node, so [space logic](logic.md) can show, hide, move or press them: the layer fields `name`, `file` (by convention in `props/`), `voxel`, `bounds`, `materials`, `collide`, plus `position` (where the model's world point (0, 0, 0) goes) and `yaw`. `collide: "auto"` needs yaw 0 |
| `zones[]` | Logic zones: `name` and `box` (`lo`, `hi` in metres). The room notices avatars entering and leaving. `round: true` (version 10): only the upright cylinder that fills the box, so a ring on the ground has no corners |
| `interactables[]` | What visitors can press: `name`, `position`, `range` (default 2.5 m), `prompt` (up to 40 characters), `nodes` (props or layers a tap on screen may hit) |
| `panes[]` | Where 2D panes show ([panes.md](panes.md)): `name` (a pane of `logic.panes`), `position` (the pane's centre), `size` (`[width, height]` in metres, 0.25 to 16), `yaw`, `pitch` (degrees); the pane faces +Z after yaw, like a portal |
| `logic` | The rest of `logic.json`: `things`, `lights`, `panes`, `sounds`, (version 5) `portals`, (version 7) `hud` and `min_app`, and (version 9) `palettes`, up to 6 `hud` stats with `timer` and `if`, and (version 10) `game` ([logic.md](logic.md#logicjson)). The rules themselves are a file of the folder, `logic/rules.json`, read by wsd only. A space with `logic`, `zones`, `interactables` or `npcs` gets a built `logic.json` and `"logic"` in its `space.json` |
| `npcs[]` | Characters the room walks ([npcs.md](npcs.md); version 6): `name` (the logic name rules use), `position`, `yaw`, `title` (over its head), `avatar` (`builtin:<id>`, or a `.vrm`/`.glb` of the space) or `model` (a creature `.glb` with idle and walk animations), `speed` (m/s, default 1.4), `prompt` and `range` (something to talk to), `notice` (metres for `npc.near`), `look_at_players`, `visible` |
| `nav` | Where NPCs can walk (version 6): `"auto"` makes the graph from the colliders on every build ([npcs.md](npcs.md#nav)), or a graph by hand, `{"points": [[x, y, z]...], "links": [[a, b]...]}`. Either way the build writes `logic/nav.json`, which wsd keeps to itself |
| `credits[]` | The spaces this one was remixed from (version 10), the newest first: `title`, `by` (its maker's name, when they let it show) and `address` (such as `make.example.org/garden`). At most 16. The server adds an entry when someone takes a copy, and the build puts the list in `space.json`, where the app shows "Remixed from" |
| `pictures[]` | Pictures on walls (version 10): `name`, `file` (a `.png` or `.jpg` in the folder `pictures/`, such as `pictures/cat.jpg`, or a built-in one: `builtin:aurora`, `balloons`, `blocks`, `city`, `flower`, `hills`, `sunset`, `waves`), `position` (the middle of its bottom edge, at the wall), `yaw` (0 faces +Z), `size` (its longer side, 0.25 to 12 m), `frame` (a colour; without one it is a plain canvas) and `lit` (`true`: it glows a little, for dark rooms). At most 32, each up to 2,048 pixels a side and 4 MB. The frame is made of 0.0625 m cubes and fits the picture's own shape; what the last cube leaves over is cut from the picture's edges, never stretched. See-through pixels stay see-through, so a sticker or a logo without a frame shows the wall. A picture up to 128 pixels a side is drawn as pixel art, with hard edges. It becomes part of `scene.glb`; the file itself is not served. Every app shows them |
| `sets[]` | Prop sets ([logic.md](logic.md#prop-sets); version 7): `name`, `models` (each a `.vox` with the layer fields `name`, `file` (by convention `sets/<set>/<model>.vox`), `voxel`, `bounds`, `origin`, `materials`; the model's world point (0, 0, 0) sits on the item's point), `positions` or `grid`, and the `logic.json` set fields `yaw`, `initial`, `labels`, `prompts`, `range` and (version 10) `touch` and `spin`. The build packs each model to `sets/<set>/<model>.glb` (at most 1 500 triangles; glow cubes glow but give no light) and lists them in `logic.json`. Set models never collide |
| `canvases[]` | Build canvases ([logic.md](logic.md#canvases); version 9): `name`, `position` (the low corner), `yaw` (0, 90, 180 or 270), and the `logic.json` canvas fields `size`, `voxel`, `palette` (colours, or a `logic.palettes` name), `initial`, `builders`, `prompt`, `range`. The build writes them to `logic.json` (`position` becomes `at`). Blueprints are `.vox` files in `blueprints/`; the build draws each as `blueprints/thumbs/<name>.png` for panes |
| `pieces[]` | Pieces from the piece library ([pieces.md](pieces.md); version 9): `kind`, `name` (at most 16 letters, digits and `_`; it prefixes everything the piece makes), `position`, `yaw` and `settings`. The build expands each into props, lights, zones, panes, NPCs, logic and its own rules (`logic/pieces.json`, which `logic/rules.json` must `include`) before building, so a piece costs no more than writing those by hand |
| `game` | A game with rounds ([game-rules.md](game-rules.md); version 10): `title`, `teams`, `round`, `win`, `lives`, `keep_wins`, `counters` and `rules`. The build turns it into rules like a piece's |
| `editor` | The in-app editor's own state (camera, grid, last colours; version 9). The build ignores it |
| `props[].stamp` | (version 9) The name of the editor stamp a prop came from, so the editor can find its copies. The build ignores it |
| `districts[]` | (version 9) Parts of a big space streamed on their own ([Districts](#districts)): `id` (1-64 letters, digits, `_` or `-`), `folder` (a source folder of the district's world, by convention `districts/<id>`), `load` and `free` (streaming radii in metres from the district's box, 1 to 10 000; default 60 and 1.5 x load) and `covers` (ids of coarser districts it stands in for) |
| `traffic[]` | (version 9) Traffic lanes ([Traffic](#traffic)): `name` (1-64 letters, digits, `_` or `-`), `path` (2 to 64 points `[x, y, z]` in metres), `speed` (0.5 to 80 m/s), `count` (1 to 256 cars), `loop` (default `true`: round and round, closing back to the first point; `false`: back and forth) and `models` (1 to 4, each a `.vox` with the layer fields `name`, `file` (by convention `traffic/<lane>/<model>.vox`), `voxel`, `bounds`, `origin`, `materials`). Traffic never collides |
| `edges` | `"wall"` (the default, for every version) or `"open"` (version 8): invisible walls just outside the box round every collider, from the bottom of the lowest to 6 m over the highest, so people can't walk or run off the world. They stop avatars only: the camera and taps pass through them ([portals.md](portals.md#arriving-and-leaving)) |

### Districts

A space bigger than a phone can hold at once (the 0.4.0 Neon City) is split into districts: each is built to its own `districts/<id>.glb` and listed in `space.json` as a chunk, which the app streams around the camera ([performance.md](performance.md#chunk-streaming-clientruntimechunk_streamergd)). The base scene keeps the parts everyone needs at once: spawns, portals, logic, panes and NPCs, usually with the ground's collider.

Districts stream in rings. A near district (fine cubes, `load` 60) covers a mid-ring tile of the same ground in coarse cubes (`load` 350), which stands in for it from far away; a mid tile may itself cover a still coarser far block (Neon City: 40, 250 and always), and the rings nest. The app hides a covered tile only once every district covering it is in the scene, and keeps a district until the tile it covers is back, so there are no holes and nothing is drawn twice. Cover a tile with one district, or with districts that load together: while only some of them are in, the tile still shows and overlaps them. Give a mid tile one big mesh chunk (`chunk` the tile's size), so the whole mid ring costs a draw call a tile.

A district's `folder` holds a `voxspace.json` of world only: `format`, `version`, `budget` (its own triangle budget, default 160 000), `materials`, `layers`, `lights`, `colliders`, `props` and `traffic`. Anything else belongs in the base `voxspace.json`, and the build says so. The edge walls go round the colliders of the base scene and every district, and `"nav": "auto"` walks every district's colliders.

`wsd build` builds the districts in parallel (one per core, at most 8 at once). A generator adds one with `SpaceScene.district(id, make, load, free, covers)`; `make` must pickle, such as `functools.partial(MyDistrict, x, z)`, because the kit lays districts out in several processes. Spaces published from the app can't have districts: they stay within 128 m and load whole. `tools/gltfgen/district_fixtures.py` builds the 3 x 3 test city the streaming tests fly through.

### Seats

A seat is a spot on a bench, a chair or a ledge where visitors can sit (0.4.0). Walk up to one and the interact prompt says **Sit** (E, X on a gamepad, or the Interact pill); the avatar sits down facing the seat's `yaw` and holds the sit pose, which others see as usual, until you move or jump, when it stands up in front of the seat. Sitting is each visitor's own: it needs no rules and works in spaces with no `logic.json`. A bench is a row of seats about 0.6 m apart; give each its own name. The build writes each seat as a node with the `OMI_seat` glTF extension (its back, knee and foot points), so seats made in Blender with an OMI exporter work too ([protocol.md](protocol.md#scenes)). The app's sit pose fits a seat 0.45 to 0.5 m high best: higher seats leave the feet hanging.

### Traffic

Cars, boats and drones that move along a path: `count` copies of the lane's models, spaced evenly and taking turns, at a steady `speed`. A model's world point (0, 0, 0) rides the path with its front (-Z) facing the way it goes, so build a car round its middle bottom, nose towards -Z. The app draws each model of a lane once (a MultiMesh) and moves every car in the vertex shader from the room's shared clock, so everyone in a room sees the same cars in the same places and a lane costs no per-car work on the CPU: 400 cars on 12 lanes take under 0.01 ms of a desktop frame. Lanes are drawn up to 150 m away on Low quality, 300 m on Medium and all of them on High.

Each model is drawn once per car, so it is held to 800 triangles (the build says when one is over). Cars keep their undersides (a drone flies over people's heads), glow and neon cubes glow (neon animations included) but give no light or spill, and cars never collide: they are scenery. Apps from before 0.4.0 show no traffic. A district may hold traffic of its own, so a district's cars stream with it. `tools/gltfgen/traffic_fixtures.py` builds the 400-car test town.

### How cubes map to the space

A layer file is a MagicaVoxel `.vox` (version 150 or 200). Models are placed by the scene graph's translations (each model by its centre, `size // 2`); a file without a scene graph may hold one model at the origin. Files the kit writes split big layers into models of at most 256 cubes a side.

File cube (X, Y, Z) is the space cube whose low corner is `origin + voxel * (X, Z, -Y - 1)`: the editor's Z is up, and its Y points away from the viewer, which is north (-Z) in the space. So the editor's front view looks north, as a person who just arrived does.

The build is deterministic: the same source gives the same `scene.glb` on every OS, so `space.json` can carry its hash, and `python tools/build.py space DIR --check` (or `wsd build --check DIR`) fails when the committed `space.json` is stale. `voxspace.json` has one way of being written (key order kept, whole numbers whole, long lists of numbers on one line), so the kit, the app's editor and wsd save a source they did not change byte for byte.

## The voxel kit (generators)

`tools/gltfgen` holds the kit the sample generators share (numpy is its one dependency; `build.py` installs it). It lays a space out and saves it as a source; wsd builds the source:

- `voxel.py`: `Palette` and `VoxelGrid` with brushes (`box`, `cylinder`, `ring`, `ellipsoid`, `cone`, `slope`, `region` for any numpy mask, `extrude` for character pictures) and patterns (`bricks`, `planks`, `slabs`, `stripes`, `noise`, `checker`), integer maths only. Positions snap to the nearest cube, half a cube up. A box too thin to hold a cube is an error, because nothing would be drawn; `mark` paints a floor's surface instead (road lines, tiles).
- `voxfont.py`: a 3 x 5 block font for signs (the font of the piece library, `server/internal/pieces/library/font.json`).
- `vox_import.py`: stamp a `.vox` prop into a grid, turned in quarter turns.
- `voxmesh.py`: a plain mesher for the kit's own models (the characters below); spaces are meshed by wsd.
- `voxchar.py`: voxel characters: `Sculpt` (a cube grid painted with numpy masks, `coarsen` for a far copy), `write_vrm` (a skinned VRM 1.0 person, such as the farm's Mabel), `write_creature` (a creature with node clips, such as the hen) and `person()` (a person from parts: `SHOES`, `LEGS`, `TOPS`, arms, head, face and `HAIR`, each style one function, coloured from a look), which makes the built-in avatars (`client/avatar/models/looks.json`).
- `spacegen.py`: `SpaceScene` (layers, colliders, spawns, `seat()`, portals, cameras, `npc()`, `nav`, `district()`) and `build_space()`, which saves the scene as a source and runs `wsd build` on it.
- `citykit.py`: Neon City's parts (0.4.0): one palette for every ring (`palette(spill=False)` keeps the indexes), a `Block` (a 0.25 m street grid under 12 m and a 0.5 m tower grid over it, with colliders and lights), streets with lane lines and zebra crossings, lamps, signs (`board_sign`, `blade_sign`, `billboard`), towers with ribbon windows or office floors, podiums with shopfronts, walkways, sky bridges, stairs (any step size), holo ads, glowing trees, container yards, quayside cranes, cars, buses, water taxis, `coarse()` for the 1 m and 4 m copies (glowing colours weigh three times, so lit windows survive) and `stamp()` for `.vox` props in city colours. `samples/city` shows it in use.
- `voxspace.py`: writes sources: `export_scene`, `new_space`, `.vox` world files, `auto_boxes`.

## Building with wsd

wsd builds every voxel space, in Go (`server/internal/voxbuild`), so a server can build a source without Python (the creator kit uploads sources and wsd builds them):

```sh
wsd build spaces/garden                  # scene.glb, space.json, logic files, then checks them like wsd validate
wsd build --check samples/starter        # fails when the committed space.json or logic files are stale
wsd build --out /srv/spaces/garden spaces/garden   # build into another folder, with the files the space serves
```

`python tools/build.py space DIR` builds wsd (this needs Go; or set `WSD_BIN` to a wsd binary) and runs `wsd build`. A sample's `generate.py` does the same: it saves its scene as a source in `build/sources/` and hands that to `wsd build --out`. The build writes `scene.glb`, `space.json`, `logic.json`, `logic/nav.json` (with `"nav": "auto"`), the districts, the set models, `views.json` and the blueprint pictures. It builds the plaza in under a second and Neon City in under a minute, most of which is laying the city out.

`--out` copies what the space serves or the server reads (panes, sounds, rules, avatars, blueprints, canvas starts) and leaves the sources behind (`voxspace.json`, the layer, prop and set `.vox` files, scripts, READMEs). It builds into an empty folder, over an earlier build or beside a `generate.py`, never into a folder of other files. `--check --out` writes nothing and fails when a file in the folder differs from what the build makes.

How the builder is kept right (`server/internal/voxbuild`, one file per job: `source.go` reads and checks a source, `mesh.go` meshes, `neon.go` bakes neon light, `nav.go` makes walking graphs, `lights.go`, `picture.go` and `voxiso.go` draw pictures, `write.go` writes the files):

- `go test ./internal/voxbuild` builds small tricky sources (`testdata/<name>/voxspace.json`) and compares every file with `testdata/<name>/expected`; `-update` rewrites them after a change you meant, for the pull request to show. The committed hash of every sample's `space.json` does the same for whole spaces (`python tools/build.py assets --check`).
- The bytes must not depend on the processor: in Go, a product that is then added must be rounded first (`float64(a*b) + c`), or arm64 rounds once where x64 rounds twice. `python tools/build.py rounding` looks for such places in the compiled code, and CI builds every sample on x64 and arm64. Go also works out constant expressions exactly (`1 - 2*0.06`): compute such values from variables.
- `python3 tools/gltfgen/voxedit_fixtures.py` rewrites the app editor's fixtures (a source past the `.vox` model limit, voxspace.json formatting, colliders) and `python3 tools/gltfgen/templates.py` the editor's start templates ([creating.md](creating.md)); `build.py test py` fails when either is stale.
- Numbers keep their kind: a whole number in `voxspace.json` stays whole in the files the build writes (`server/internal/pyjson`).

## See also

- [samples/README.md](../samples/README.md): the sample spaces, and their generators' docstrings for examples
- [authoring.md](authoring.md): other styles, by hand
- [pieces.md](pieces.md): ready-made pieces (signs, doors, NPCs, games) a source lists by name
- [logic.md](logic.md), [npcs.md](npcs.md), [panes.md](panes.md), [sky.md](sky.md): what a voxel space can add
- [packing.md](packing.md): smaller downloads
