# Client UI

The app's screens are Godot Control nodes styled by one theme. This page
covers the parts every screen shares (plan M6.18, M6.15), the start page,
places and tabs (M6.10, M6.1, M6.3), the phone layout and HUD (M6.11,
M6.12), settings (M6.2) and error pages (M6.16).

## Theme and UI size

- Canvas units are dp. `Ui.apply_display_scale()` sets the root window's
  content size to its pixel size divided by `Platform.dp_scale()` (Android
  dpi/160, iOS and macOS the screen scale, Windows dpi/96), so a 48 dp
  button is about 9 mm on any screen. It runs again on resize and rotation.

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
| `IconButton` | Icon (and optional text) button, at least 48 dp |
| `RoundButton` | Round thumb button that takes any finger (works while the stick is held); can hold an input action and show a badge |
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

## Phone layout and HUD

`HudLayout` (`client/shell/layout/`) places every in-space control. Controls
register with a slot instead of anchoring themselves:

| Slot | Phone (short side under 600 dp) | Larger screens |
| --- | --- | --- |
| `TOP` | Back, title pill (lock, title, host) and ⋯ | full toolbar and address field |
| `TOP_END` | people count chip | same |
| `BANNER` | under the top row (reconnecting banner) | same |
| `LOG` | chat lines under the top row | bottom left |
| `THUMB` | jump in the corner, chat to its left, people above | same, without jump on non-touch screens |
| `HINT` | stick hint, bottom left | same |

On phones the chrome fades to 25% after 4 s while you explore and comes
back on a tap on it or in the top 48 dp. It stays up while loading, on
errors, and while a sheet, the portal card or a room card is open.
`test_layout.gd` checks four screens (phone both ways, tablet, desktop):
every control at least 48 dp, inside the safe area, nothing overlapping.

- The ⋯ menu and a tap on the title pill open `AddressSheet`: the address
  field with suggestions and chips for Forward, Reload, Bookmark, Home and
  Settings.
- Chat on phones is a bottom sheet that sits on the on-screen keyboard
  (`Platform.keyboard_height()`); larger screens keep the inline field.
- Spaces lock phones to landscape; the start page turns freely.
- Android Back (`main.handle_back()`): closes the topmost open node in the
  `back_closable` group (sheets, chat, settings, room card), else goes back
  a space, else to the start page, else leaves the app.

## Settings

`SettingsScreen` (`client/shell/settings/`) is one page on phones held
upright and two panes from 720 dp wide. Each change is written through
`UserSettings` (`[webspace]` in `user://settings.cfg`) and emitted as
`changed(key, value)`; `main.apply_setting()` applies it live.

To add a setting: a key and default in `UserSettings.DEFAULTS`, a row in
`SettingsScreen`, a line in `main.apply_setting()`. About > Licences lists
`Licences.LIST`, which `test_settings.gd` keeps equal to the shipped rows of
THIRD_PARTY.md.

## Errors

`ErrorCatalog` (`client/shell/errors/`) holds every problem in plain words:
the 11 navigation kinds (`SpaceRuntime.ERROR_KINDS`) and the room problems
(`PresenceSync.PROBLEM_KINDS`), each with an icon, a tone, a title, a
sentence naming the host, and one or two actions. `test_errors.gd` fails if
a kind has no entry.

- `ErrorPage` shows navigation errors under the top bar. "Space not found"
  suggests a bookmark or history address a typo away. Network and download
  errors probe the server (HTTP HEAD on a worker) with back-off 2, 4, 8, 15,
  30 s and re-open the space once it answers.
- `RoomNotice` keeps the space open: a banner while reconnecting (Retry
  now), a card for a password, removal, a closed or full room, or the same
  identity joining elsewhere.
