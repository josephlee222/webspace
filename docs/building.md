# Building on a canvas

From 0.4.0 a space can have canvases: boxes of small blocks that visitors build in, such as the build yard's benches or a shared mural. This page is how building works in the app. How a space sets canvases up, who may build and how the room checks edits are in [logic.md](logic.md#canvases).

**For:** visitors who build, space makers planning a building game, and contributors to the build view.

## Opening the build view

Walk up to a canvas you may build on: its prompt says "Build" (the Interact key, E or X on a gamepad, or the Interact pill on a phone). The build view opens and the camera swings round the canvas. Back (top left), Esc or gamepad Start goes back to walking. The view also closes by itself when you leave the space or the room stops letting you build there (the round ends, the owner takes the canvas back).

While building, the walking controls step aside: the top bar, chat lines, the thumb cluster and the stick. The space's stat chips stay under the top row, so a game can show a timer or a score while you build ([logic.md](logic.md#hud-stats)).

## Tools

| Tool | Does |
| --- | --- |
| Place | Puts a block of the chosen colour on the face you point at (on the floor of the canvas, or against a block) |
| Erase | Takes the block you point at away |
| Pick | Takes the colour of the block you point at, then goes back to Place |
| Mirror | Every edit is copied across the canvas's middle (left to right), for symmetric builds |
| Undo, Redo (top row) | Up to 64 steps back; a painted line is one step |

The colour bar along the bottom holds the first colours of the space's palette; `⋯` opens all of them. Your edits show at once and are sent to the room in small batches; if the room refuses one (too far, too detailed, not yours any more) it rolls back.

## Keeping a copy

**Keep a copy** (the download button beside the canvas's name) keeps what is on the canvas:

- **Save as a .vox file** asks where to save it (the system's save picker: a Downloads or Files folder on phones) as a MagicaVoxel file in the canvas's colours, named after the canvas. MagicaVoxel opens it, and a space maker can use it as a blueprint or a canvas's starting blocks.
- **Add to my stamps** puts it, cut down to its blocks, among your stamps in Create ("Saved by you" in the editor's Stamps sheet), ready to place in a space of your own ([creating.md](creating.md)).

Blocks going on make a soft knock and blocks coming off a lighter pop, played in the app at once (Settings > Sound > Space sounds). When a game says a build is finished (a `confetti` sound, such as the yard's finished blueprint or a build-off win), little blocks in the canvas's colours burst over it.

## Touch

| Gesture | Does |
| --- | --- |
| Tap | Uses the tool on that spot |
| Drag | Turns and tilts the camera round the canvas |
| Hold, then drag | Paints: places (or erases) along the line your finger draws, on the layer where it started |
| Pinch | Zooms in and out |
| Two-finger drag | Pans across the canvas |

Each placed block gives a tiny tick of vibration (Settings, Controls, Vibration turns it off).

## Mouse and keys

| Input | Does |
| --- | --- |
| Click | Uses the tool; click and drag paints a line |
| Right click | Erases |
| Alt and click | Picks a colour |
| Middle drag | Turns and tilts; with Shift it pans |
| Wheel | Zooms |
| W A S D, arrows | Turn and tilt |
| 1 to 9, 0 | The first ten colours |
| [ and ] | Previous and next colour |
| M | Mirror |
| Ctrl+Z, Ctrl+Y (Cmd on macOS) | Undo, redo |

On desktops a keys card lists these from your own bindings; its × hides it. Settings, Controls has a Building group to change them. A key can do one thing walking and another building (A jumps when walking and places when building) without counting as a clash.

## Gamepad

| Button | Does |
| --- | --- |
| Left stick | Moves the cursor |
| Right stick | Turns and tilts |
| A | Uses the tool |
| B | Erases |
| Start | Back to walking |
| X | Picks a colour |
| Y | Mirror |
| D-pad left, right | Previous and next colour |
| D-pad down, up | Undo, redo |
| Bumpers | Zoom |

## Performance

The build view only changes what the canvas draws while you build: the canvas splits into 8×8×8 regions and each edit re-meshes the regions it touches on a worker thread, so editing costs about the same on any size of build ([logic.md](logic.md#canvases)). The cursor is one see-through box, and the build view's controls are ordinary UI, laid out again only when the screen changes shape.

## See also

- [logic.md](logic.md#canvases): canvases, blueprints, slots and the rules that run a building game
- [creating.md](creating.md): the editor, where saved stamps go
- [ui-screens.md](ui-screens.md#build-view): how the build view is put together
