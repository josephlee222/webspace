# Client UI

The app's screens are Godot Control nodes styled by one theme. This page
covers the parts every screen shares (plan M6.18, M6.15) and the start page,
places and tabs (M6.10, M6.1, M6.3).

## Theme and UI size

- `client/ui/theme.tres` is the project theme (`gui/theme/custom`), so every
  Control uses it with no setup. Restyling is an edit to this one file, in
  the Godot editor or by hand.
- Sizes in it are dp at UI size 1.0. The `Ui` autoload (`client/ui/ui.gd`)
  rewrites the project theme's sizes from an untouched copy when the UI
  size changes (0.8x to 1.5x, saved as `webspace/ui_scale` in
  `user://settings.cfg`), so screens need no scaling code.
- Colours for code come from the theme's `Palette` type: `Ui.color(&"accent")`.
- Type variations: `FlatButton`, `AccentButton`, `ChipButton`, `DashedButton`,
  `HeadingLabel`, `TitleLabel`, `MutedLabel`, `CaptionLabel`, `AddressEdit`,
  `Card`, `ChipCard`, `Sheet`, `Toast`, `Page`, `Toolbar`.
- Font: Varela Round with a system fallback for scripts it lacks. Headings
  use the same file with synthetic bold (a FontVariation), not a second font.

## Icons

Lucide SVGs live in `client/ui/icons/`, only the ones the app uses, each
imported as Keep File so the app rasterises the SVG at the exact pixel size
it is drawn at. Use `Ui.icon(&"name", size_dp)` or `IconButton.make(&"name",
"Tooltip (Shortcut)", action)`.

To add one: copy `icons/<name>.svg` from `lucide-static` (version in
VERSIONS.md), add a `<name>.svg.import` with `importer="keep"`, and add the
name to `UiIcons.NAMES`. `test_ui_kit.gd` fails if the folder and the list
differ, if code asks for an unlisted icon, or if an icon is never used.

## Kit controls (`client/ui/kit/`)

| Control | Use |
| --- | --- |
| `IconButton` | Icon (and optional text) button, at least 44 dp |
| `Card` | Tappable surface: `pressed`, and `long_pressed` on a hold or right click |
| `Sheet` | Bottom sheet on phones, side panel on desktop; content goes in `content` |
| `Toast` | `Toast.say(parent, "Bookmark added")` |
| `SliderRow`, `ToggleRow`, `SegmentedRow` | Settings rows |

"Phone layout" means the viewport's short side is under 600 dp
(`Ui.is_compact()`).

## Motion

The `Motion` autoload (`client/shell/motion.gd`) runs every animation, so
call `Motion.show(node, Motion.Kind.RISE)` and `Motion.hide(...)` instead of
setting `visible`. Durations: fast 120 ms, standard 200 ms, slow 320 ms;
leaving runs a third shorter. Tweens touch only modulate, scale and
position, and a node inside a container is moved relative to where the
container puts it. Reduce motion (settings, else the OS: Android "Remove
animations", iOS Reduce Motion, Windows "Animation effects") turns every
kind into a 100 ms fade. Tests that check `visible` right after a hide call
`Motion.finish_now(node)` first.

## Places: history and bookmarks

- Native `PlacesStore` (core `places.cpp`): history (one entry per address
  without `#spawn`, newest first, capped at 500) and bookmarks (full
  address, in the person's order). One versioned JSON file,
  `user://places/places.json`, written atomically on a worker thread at most
  once per frame. An unreadable file is kept as `.bak` and places start
  empty; a file from a newer app is left alone and not saved over.
- Storage is behind the native `PlacesStorage` interface, so a synced store
  can replace the file without changing the app.
- The `Places` autoload wraps it for GDScript, copies space thumbnails into
  `user://places/thumbs/` (at most 320x180, on a worker thread) and decodes
  them off the main thread for the start page.
- The star in the bar (Ctrl+D) bookmarks the open space; Ctrl+H opens the
  history sheet.

## Start page

Shown at launch unless a `--url`, `--space` or `webspace://` link opened
something, from the Home button, and as the new-tab page. While it shows,
3D rendering is off (`Viewport.disable_3d`), low-processor mode is on and the
avatar and touch stick are off. The "Try a sample" card opens the plaza
bundled with the app, which needs no network.

## Tabs

`Tabs` (`client/shell/tabs.gd`) keeps one live space. Other tabs are
suspended: the room is left and the scene freed, and only the address, title,
where the avatar stood and the tab's own Back/Forward history are kept.
Switching back reopens the space from the asset cache. Ctrl+T, Ctrl+W,
Ctrl+Tab and Ctrl+Shift+Tab; the tab strip shows on larger screens (the full
desktop toolbar is M6.13, phones get tabs from the menu in M6.11).
