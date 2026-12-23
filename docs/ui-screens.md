# Client UI screens

What each part of the app does and where its code lives: places, the start page, tabs, the phone layout and HUD, settings, errors, the desktop shell and window, and the debug menu.

**For:** contributors changing a screen, and anyone checking how the app behaves.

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
  them off the main thread for the start page, History and suggestions.
- A space with no thumbnail of its own gets a picture of the view when the
  person leaves it (`ViewThumbnails` on `SpaceRuntime.leaving`: one small
  frame from the active camera, without the HUD; `Places.save_view` crops,
  shrinks and encodes it on a worker).
- The star in the bar (Ctrl+D) bookmarks the open space; Ctrl+H opens the
  history sheet.

## Start page

Shown at launch unless a `--url`, `--space` or `webspace://` link opened
something, from the Home button, and as the new-tab page. While it shows,
3D rendering is off (`Viewport.disable_3d`), low-processor mode is on and the
avatar and touch stick are off. The "Try a sample" card opens the sample
bundled with the app, which needs no network: the plaza, unless
`webspace/bundled_sample` in `client/project.godot` names another folder
under `samples/` (`BundledSample`; `build.py assets` and `export` copy it to
`res://spaces/sample/`, and the card takes its name from its `space.json`).

It is the `start` screen (`client/screens/start/`): `StartModel` turns
`Services.places` into bookmark and card rows and emits `open_requested`,
`sample_requested`, `history_requested` and `settings_requested`, which AppNavigation
connects. Address suggestions here, in the phone's address sheet and in the
desktop address bar are the kit's `SuggestList`, fed by
`AddressModel.suggest(text, limit)`.

## Tabs

`Tabs` (`client/app/tabs.gd`) keeps one live space. Other tabs are
suspended: the room is left and the scene freed, and only the address, title,
where the avatar stood and the tab's own Back/Forward history are kept.
Switching back reopens the space from the asset cache. Ctrl+T, Ctrl+W,
Ctrl+Tab and Ctrl+Shift+Tab; the tab strip shows on larger screens (on desktops in the
toolbar, see Desktop shell; phones reach tabs from the menu).

## Phone layout and HUD

`HudLayout` (`client/hud/`) places every in-space control. Controls
register with a slot instead of anchoring themselves:

| Slot | Phone (short side under 600 dp) | Larger screens |
| --- | --- | --- |
| `TOP` | Back, a two-line title pill (lock; title over host, as wide as its text up to 300 dp) and ⋯, drawn 40 dp tall, 8 dp from the top | full toolbar and address field |
| `TOP_END` | nothing: the people count is a badge on People | people count chip |
| `BANNER` | under the top row (reconnecting banner) | same |
| `GAME` | a game's score bar and the line under it, in the middle: level with the bar's buttons where they leave it room, else under them | in the middle, under the toolbar |
| `CENTRE` | a game's countdown and result, a little above the middle | same |
| `LOG` | 3 small chat lines under the top row, at most 320 dp or 40% wide | bottom left |
| `THUMB` | jump (68 dp, hit at 80) in the corner, chat to its left, people above, Emotes above chat (48 dp) | same at 80 / 56 dp, without jump on non-touch screens; with a mouse only Emotes stays (the docked chat bar replaces chat and people) |
| `HINT` | stick hint, bottom left | same |

On phones the chrome fades to 25% after 4 s while you explore and comes
back on a tap on it or in the top 48 dp. It stays up while loading, on
errors, and while a sheet, the portal card or a room card is open.
`test_layout.gd` checks four screens (phone both ways, tablet, desktop):
every control takes taps over at least 48 dp (`Ui.touch_rect`, so a control drawn smaller counts by where it can be hit), inside the safe area, nothing overlapping; on phones the chat lines cover at most a quarter of the screen and the chat bar stays under 120 dp, above the keyboard.

- The ⋯ menu and a tap on the title pill open the `address` screen
  (`BrowserShell.open_address_sheet(typing)`): the address field with
  suggestions, icon buttons for Forward, Reload, Bookmark, Share, Home and
  Settings (names in their tooltips) and a close (x) button. On a sheet at
  least 600 dp wide (a phone held sideways) it is one row, the buttons
  beside the address, so the world stays in view; narrower, the buttons
  get a row under the address and its suggestions. The buttons go to
  `AppCommands.run` like shortcuts (`AddressModel.command`); `BrowserShell`
  leaves out the ones that cannot run (`AddressModel.set_enabled`).
- Chat on phones is a `ChatComposer`: one bar on the on-screen
  keyboard (`Platform.keyboard_height()`) with History, the message field
  with Send, and Close, and the last 3 lines see-through above it. History
  opens the full log as a panel on the left (at most 440 dp or 55% wide),
  so the world stays in view. Larger screens keep the inline field.
- Settings > Display > Chat over the world: All, Mentions or Off (`UserSettings.CHAT_OVERLAY`). The chat button's unread count still
  counts every message, and the history keeps them all.
- Spaces lock phones to landscape; the start page, tablets and unfolded
  foldables turn freely (the lock follows `Ui.is_compact()` and is checked
  again when the window resizes).
- `InputMode` (autoload, `client/input/input_mode.gd`) knows whether the
  last input was touch, mouse, keys or a gamepad. The stick, jump button and
  hint hide after keyboard or gamepad input (Bluetooth pads, DeX,
  Chromebooks) and come back on the next touch. Keys typed into a text
  field don't count.
- Camera follows (Settings, Controls, default on): with the touch stick or a
  gamepad the camera swings slowly behind the avatar while it walks,
  1.5 s after the last look input; walking back towards the camera never
  spins it. Mouse and keys steer the camera themselves.
- The stick's rim turns the accent colour and thickens while running.
- Chat names are bold in the person's colour (`Avatar.color_for` of
  their key). A line that has your display name as a whole word is bold and
  gives a double vibration. Over the world, phones keep the last 3 lines,
  cut at 90 characters and fading after 6 s (10 s on larger screens); the
  history keeps 30, whole.
- Android Back (`App.handle_back()`): closes the topmost open node in the
  `back_closable` group (sheets, chat, settings, room card), else goes back
  a space. In a space with no history the first Back shows "Press Back
  again to leave" and a second within 2 s goes to the start page. On the
  start page Back sends the app to the background (`Platform.move_to_background`),
  as Android apps do; desktops quit.
- The move stick ignores touches within 24 dp of the left edge, and on
  Android 10+ a 200 dp band of the left edge has the Back swipe turned off
  (`Platform.set_gesture_exclusion`). The stick lets go of its finger when
  the touch controls hide, typing starts, or the app pauses or loses focus.
- `AppLifecycle` (`client/platform/`) turns app pause and resume into
  signals. In a room, `PresenceSync.on_paused()` asks the room thread to
  leave after 10 s in the background; on resume it joins again with the
  reconnecting banner up.
- The screen stays awake only while a space is open.
- Share (address sheet chip): the system share sheet on Android
  (`Platform.share_text`), else the link is copied. It shares the space's
  https address, which opens wsd's page with "Play in this browser" and "Open in the
  app" (docs/hosting.md, Shared links), so it works without the app too.
- On mobile data (`Platform.is_metered()`, Android), a space that still
  needs more than 20 MB (scene plus every chunk, minus the cache) asks
  first with its size (`SpaceRuntime.download_gate`); Settings > Storage >
  "Ask before large downloads" turns it off. Declining keeps the open space,
  or returns to the start page.
- The Android launcher icon has adaptive foreground and background layers
  and a monochrome layer for themed icons (Android 13+), drawn by
  `tools/icon/make_icons.py` into `client/icon/`.

### Games

A space with a [game](game-rules.md) gets its score bar, countdown and result from the app (`client/hud/game/`): `GameModel` reads the room's `game_...` variables and the game's setup from `logic.json`, `GameHud` and `GameStage` draw it, and `GamePlace` puts it in the `GAME` and `CENTRE` slots. Taps go through all of it. Where the bar is wider than the screen it drops the teams' names first (their marks stay), then takes a second row, so nothing is cut at 150% text on a phone held upright. The bar goes away for the result, which says the same in larger type and keeps clear of the buttons.

In the world, `PeopleTeams` (`client/runtime/people/`) puts a `TeamRing` under each player and their team on their name tag, and `SetSpin` turns the pick-ups. Clocks run on the room's time, so a phone with a wrong clock shows the right seconds.

## Build view

The build view (`client/screens/build/`, route `build`, layer HUD) opens from a canvas's Build prompt (`AppBuild`) and closes on Back, Esc, gamepad Start (B erases while building), leaving the space, or when the room stops letting the visitor build there. The players' guide is [building.md](building.md).

- `BuildModel` (a `ScreenModel`) owns the camera (`CameraRig.orbit()` round the canvas, `follow_avatar()` back), the tool (Place, Erase, Pick), mirror, the colour, undo and redo (`BuildHistory`, 64 steps; a painted line is one step; their buttons sit in the top row beside Keep a copy) and sends edits in batches of at most 64 every 0.1 s. Walking input is suspended while it is open (`MoveInput.suspended`), so pad A places instead of jumping.
- `BuildScreen` draws Back and the canvas's name where the walking bar's row was (`UiStack.bar_row`, round 40 dp discs on phones), so the space's stat chips stay just under it; the walking bar, chat lines, thumb cluster and Interact pill step aside (`HudController.set_building`).
- Three shapes from named sizes: a phone held sideways has the tools (a `ToolGroup`: Place, Erase, Pick, then Mirror) in a column on the right, icons only when the names don't fit, and 10 colours along the bottom; upright, one row of four tools over 7 colours; desktops a column of tools on the right, 10 numbered colours and the keys card (`BuildKeys`, built from the live bindings). `⋯` in the colour bar opens every colour in a `PaletteSheet`.
- `BuildGestures` sorts input: touch drag turns, hold 280 ms then drag paints, two fingers pinch (zoom) and pan; mouse left places (left-drag paints), right erases, Alt+click picks, middle-drag turns, Shift+middle-drag pans, wheel zooms. A gamepad moves a cursor with the left stick.
- Screen states: `space-build` (phone sideways, desktop), `space-build-upright` and `space-pane-rating` (`client/tests/screens/build_fixtures.gd`).

## Settings

Settings is a screen (`client/screens/settings/`, route `settings`) drawn
from one table, `SettingsSchema` (`client/app/settings_schema.gd`). Each
entry gives a setting's key, default, section and row: TOGGLE (`ToggleRow`),
CHOICE (`SegmentedRow`), SLIDER (`SliderRow`, with a format), TEXT
(`TextField`), STORED (no row), or CUSTOM, a builder in `SettingCustomRows`
(`remap`, `cache`, `history`, `licences`...). An entry's `group` puts it
under a titled group (`B.section`): step `lg` between rows, `2xl`
between groups. The avatar CHOICE is a `TileGrid` of portraits
(`AvatarCatalog.portrait`, rendered by `build.py portraits`), then the
imported avatars (tagged Imported) and an Import tile that opens the
`avatar_import` page (docs/avatars.md).
Opened from a space on a landscape phone, settings are a right-edge sheet
(`UiTokens.SIDE_SHEET`) over the world that drills in place.
`SettingRows` builds the kit row for an entry; `UserSettings.DEFAULTS` comes
from the schema, so defaults live in one place.

The screen shows two panes from 720 dp wide (section `ListRow`s on the left,
the chosen one `selected`). Narrower, it is a list of sections that drills
into one section at a time; the header names it, and Back, Esc or the arrow
return to the list (`SettingsScreen.back()`). `Router.open(&"settings",
{section = "storage"})` goes straight to a section. Clearing history is a
danger button on its row with a confirm `Dialog`.

**Applying settings.** The `Settings` autoload (`client/app/settings.gd`) is
the store: `Settings.set_value(key, v)` writes `[webspace]` in
`user://settings.cfg`, emits `changed(key, value)` and runs the handlers.
The code that uses a setting registers its handler next to itself, and the
handler runs at once with the current value:

```gdscript
func bind_settings() -> void:  # MoveInput
	Settings.on(self, UserSettings.LOOK_SPEED, func(v: Variant) -> void: look_scale = float(v))
```

A handler goes when its owner (the first argument) is freed. A model hands over
a method instead of a lambda, which would keep the model alive. Parts of the app have a
`bind_settings()` that `AppSettings` calls (QualityManager, MoveInput, DebugMenu,
MouseLook, ChatPanel, PortalCard, PresenceSync, CrashReporter), so tests
that build one alone don't pick up the person's settings. `AppSettings`
binds the kit's settings (theme, UI size, space colours, Reduce motion: the
kit reads no settings file) and the ones the app owns (name, avatar, camera
follows). `Settings.open(path)` switches files (the app uses
`settings_path`; tests their own) and re-applies every handler.

To add a setting: a key constant in `UserSettings`, an entry in
`SettingsSchema`, and `Settings.on(self, key, ...)` where it is used.
`test_every_live_setting_has_a_handler` fails on a key the app applies live
with no handler (mark settings read only where they are used with
`live = false`). About > Licences lists `Licences.LIST`, which
`test_settings.gd` keeps equal to the shipped rows of THIRD_PARTY.md.

## Errors

`ErrorCatalog` (`client/app/error_catalog.gd`) holds every problem in plain words:
the 11 navigation kinds (`SpaceRuntime.ERROR_KINDS`) and the room problems
(`PresenceSync.PROBLEM_KINDS`), each with an icon, a tone, a title, a
sentence naming the host, and one or two actions. `test_errors.gd` fails if
a kind has no entry.

- The `error` screen (`ErrorScreen` over `ErrorModel`, `client/screens/error/`) shows navigation errors under the top bar: a `Thumbnail` disc
  with the icon in the problem's tone, `Text` title and sentence, the
  actions, and a "Details" toggle that opens a `Banner` with Copy. "Space not found"
  suggests a bookmark or history address a typo away. Network and download
  errors probe the server (HTTP HEAD on a worker) with back-off 2, 4, 8, 15,
  30 s and re-open the space once it answers.
- `RoomNotice` keeps the space open: a banner while reconnecting (Retry
  now), a card for a password, removal, a closed or full room, or the same
  identity joining elsewhere.

## Desktop shell

In a browser this is only the title pill and ⋯, on every screen size
([web.md](web.md#what-the-browser-does-itself)).

- Shortcuts live in one table, `Commands.LIST` (`client/app/commands.gd`):
  id, label, key and modifiers (Ctrl is Cmd on macOS). Tooltips, the menu
  and the controls list read their text from it; `AppCommands.run(id)`
  carries a command out (the shell runs Back, Forward, Reload, address,
  bookmark, history and settings itself). To add one: a row in the table
  and a branch in `run_command`.
- The app menu (`MenuScreen`, route `menu`; Esc or gamepad Start) is a
  centred card: Resume, Copy link, Bookmark, Settings, Leave to start page,
  Quit, and the current controls beside them when the window is EXPANDED.
- `MouseLook` (`client/input/`): with Settings > Controls > Click to look,
  a left click in a ready space captures the mouse; Esc frees it and opens
  the menu, and Resume captures it again. Nothing captures while a sheet,
  the menu, an error page or the full debug panel is open.
- Key and controller remapping: `InputRemap` keeps two slots per action
  (keyboard or mouse, and controller) in `[webspace_input]` of
  `user://settings.cfg` and lays them over the defaults at start.
  `RemapList` (`client/screens/settings/`) is its part of Settings >
  Controls; it saves to the file it is given (`Settings.path`). Sections in that
  file must never be named like engine settings (`input`, `display`...),
  because the file is also the project settings override.

## Desktop window and links

- `SingleInstance` (`client/platform/`): on Windows, macOS and Linux,
  exported builds (or `-- --single-instance`) listen on a loopback TCP port
  and write port, token and pid to `user://instance.cfg`. A second launch
  with a link sends `token` + address to it and quits; the running app
  opens the link in a new tab and comes to the front. A stale file (dead
  pid) or a wrong token is ignored.
- `WindowState` saves size, position, maximised and full screen in
  `[webspace_window]` half a second after a change and on close, and puts
  the window back on start, moved onto a screen that still exists.
- A move to a monitor with another density (`Window.dpi_changed`) resizes
  the dp canvas like a resize does.

## Debug menu

`DebugMenu` (`client/app/debug/debug_menu.gd`)
cycles with F3 (`toggle_debug_overlay`) or a three-finger tap: hidden, a
card (`DebugCard` in `client/hud/`: fps, worst frame, frame-time graph
against 16.7 ms, CPU/GPU render time, physics, draws, triangles, memory,
heat, round trip), and the full panel, the `debug` screen
(`client/screens/debug/`, a right-hand sheet) with tabs:

| Tab | Shows |
|---|---|
| Performance | 10 s frame graph, average, worst, 1% low, tier, 3D scale, renderer |
| Network | room state, server, protocol, tick, round trip and p95, snapshot rate and late %, bandwidth, people |
| Space | address, state, manifest, downloaded size, chunks, spawn points |
| Tools | collision shapes, wireframe, portal and spawn markers, simulated latency, respawn, reload, clear downloads, turn all off (`DebugTools`) |
| Log | the last 200 log lines (`DebugLog`, an `OS.add_logger` logger) |

`DebugModel` holds the readings (frame samples, round trips, the texts per
tab) and the tools; the card and the screen only show it. Back or Close
on the panel returns to the mode before it (hidden or the card). Copy
report puts all of it, with the last 50 log lines, on the clipboard.
Release builds show only the card (Settings > Display > Show frame rate)
unless Settings > About > Developer tools is on. Room traffic numbers come
from `RoomConnection.get_stats()`; simulated latency holds snapshots back on
the main thread (`set_simulated_latency_ms`). Hidden it does no work;
shown, frame times go into a `SampleRing` each frame and the text refreshes
4 times a second for the visible tab only (`test_debug_menu.gd` checks the
cost stays under 0.3 ms a frame). `FrameGraph` is a kit control
(`client/ui/kit/`).

## Emotes

`AppEmotes` (`client/app/app_emotes.gd`) owns the Emotes disc
and the emote wheel (`RadialMenu`, MENU layer). One input action,
`InputActions.EMOTE`, drives both: the disc sends it, and so do G and the
gamepad's D-pad up. A short press waves; holding it for `HOLD_S` opens the
wheel (wave, clap, sit, cheer) around the disc, or mid-screen for keys.
Sliding the held finger or pointer to an emote and letting go plays it;
letting go in the middle, or after a key hold, leaves the wheel open for a
tap, arrows and Enter. A gesture holds until the avatar moves, and
others see it through the avatar's anim code (`docs/realtime.md`).

## See also

- [ui.md](ui.md): the recipe every screen follows
- [ui-kit.md](ui-kit.md): the controls and overlays these screens use
- [performance.md](performance.md): how the app stays at 60 fps in a space
