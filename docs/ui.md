# Client UI

The app's screens are Godot Control nodes styled by one theme. This page
starts with the recipe every piece of UI follows (UI structure plan, S0 to
S5: https://claude.ai/artifact/W3RPp7X7D8Skuwh1tbm8oM), then covers the
parts every screen shares (plan M6.18, M6.15), the start page, places and
tabs (M6.10, M6.1, M6.3), the phone layout and HUD (M6.11, M6.12), settings
(M6.2), error pages (M6.16) and the debug menu.

## The recipe

New UI follows these rules; `python tools/build.py lint` and the GUT suite
check them, with no exceptions left (every allow-list is empty since S5).

1. **A view and a model.** Anything with data is a view (`extends Screen`,
   or a plain Control in `client/hud/`) over a model (`extends ScreenModel`).
   The model holds the data and the actions and talks to services
   (`Services`, `SpaceRuntime`, `PresenceSync`, `Places`, `Settings`); the
   view builds once, renders the model on `changed`, and calls the model's
   methods. Views never name a service.
2. **Someone else opens it.** Screens open through the `Router`
   (`Router.open(&"history")`); views that live in the HUD are shown by
   their owner (`HudController`, `App`), which also tracks them on
   `UiStack`. A view may animate its own parts (`Motion.show(panel)`), never
   itself.
3. **Trees from `B`, looks from the kit.** Containers and buttons come from
   the layout helpers (`B.vbox`, `B.card`, `B.button`...); controls from the
   kit (`TextField`, `Text`, `ListRow`, `ListView`...); spacing from theme
   variations; colours from `Ui.color()`; sizes from tokens or the view's
   own named `*_DP` constants (`Ui.dp(CARD_MAX_DP)`, `Ui.dp_size(THUMB_DP)`).
4. **Small files.** A view stays under 350 lines; split it into parts
   (`ChatPanel` -> `ChatLog`, `ChatComposer`, `ChatHistory`, `PeopleSheet`).
5. **The kit knows no app.** `client/ui/` never names a class from
   `client/app/`, `client/hud/` or `client/screens/`; the app applies its
   settings to the kit (`AppSettings`: scheme, UI size, space colours,
   Reduce motion).
6. **Pictures and tests in the same PR.** A changed screen updates its
   baseline (`build.py screens --update`); a new one gets a fixture state, a
   test file and an audit entry (below).
7. **Text a translator can reach.** Plain literals on controls need
   nothing; built sentences translate their template
   (`tr("Going in %.1f s") % left`), data is shown with `B.data()`, and the
   template is regenerated with `build.py strings --update`
   (Text and translation, below).

### Where code goes

| Folder | Holds |
| --- | --- |
| `client/app/` | The composition root (`App`) and its parts, the `Router`, `Routes`, `Screen`/`ScreenModel` bases, `Services`, `AppState`, the `Settings` store and schema, and app data: `Places`, `Tabs`, `Commands`, `UserSettings`, `ErrorCatalog`, debug tools (`app/debug/`) |
| `client/screens/<name>/` | Screens opened through the Router: `<name>_screen.gd` + `<name>_model.gd` (start, address, history, settings, download, menu, error, debug) |
| `client/hud/` | Views over a space: `BrowserShell` and its parts, chat (`hud/chat/`), `HudLayout`, `PortalCard`, `RoomNotice`, `TabStrip`, `DebugCard`, each with its model beside it |
| `client/ui/` | The theme, `Ui`, `UiStack`, `Motion`, `B`, `Bind` and the kit (`client/ui/kit/`); no app knowledge |

`client/shell/`, where all of this started, is gone since S5.

### Screens and the router (`client/app/`, `client/screens/`)

Menus, sheets and pages that open over the app are **screens** (UI structure
plan, bundle S1). Each lives in `client/screens/<name>/` as two scripts:

- `<name>_screen.gd` (`extends Screen`): the view. `build()` makes the tree
  once from the kit and the layout helpers; `enter(args)` runs on every
  open, `leave()` on every close; `back()` returns true when the screen
  handled Back itself (a drill-down going up a level). It never opens or
  closes itself with `Motion` or `UiStack`: set `show_kind`/`hide_kind`, or
  override `present()`/`conceal()` when it wraps a `Sheet`.
- `<name>_model.gd` (`extends ScreenModel`): data and actions. It reads
  services from `Services` (`Services.places`, or `Services.find(name)`),
  emits signals the app listens to (`MenuModel.command`,
  `HistoryModel.open_requested`), and calls `notify_changed()` after a
  change; `changed` fires once per frame however many changes came in.

The `Router` autoload opens them: `Router.open(&"history")`,
`Router.close(id)`, `Router.is_open(id)`, `Router.top()`. Routes are listed
in `client/app/routes.gd` (screen, model, UiStack layer; `closable = false`
for a screen Back never closes, like the start page in the HUD layer).
Screens: `start` (HUD), `address` (phone address sheet, SHEET),
`history` (SHEET), `settings` (PAGE), `download` (the mobile-data question,
DIALOG), `menu` (MENU), `debug` (the full debug panel, SHEET) and `error`
(the error page, HUD layer, not closable). A route with `host = &"under_hud"` goes into the host mounted
with `Router.mount(node, &"under_hud")`, which the app places under the
in-space top bar, so the error page leaves Back and the address usable.

**about: pages.** An address field that gets `about:history`,
`about:settings` (`about:settings/display`, `about:settings/when-the-app-opens`
open a section), `about:menu` or `about:start` (also `about:home`) opens
that screen instead of a space: `Router.open_uri(text)` returns false for
anything else. Pages are listed in `Routes.ABOUT`; the app adds the ones it runs
itself through `Router.about_handlers`. Unknown `about:` names show a
snackbar. They work in the address fields only, not from `webspace://`
links: an outside link never drives the app's own pages. Models are made on
first use, so the app connects to them at start; views are made on first open
into the host the app mounts (`Router.mount`), and `Router.trim()` frees the
views of closed screens on low memory (models stay, so a screen comes back
as it was).

**Back** goes through `Router.back()` (`App.handle_back()`): the screen
that owns the top overlay gets `back()` first, then the top overlay closes
(`UiStack.close_top()`), and with nothing open `Router.fallback_back` runs
(back a space, to the start page, or out of the app). `test_router.gd` holds
the order as one table; add a row when a screen changes it.

**Layout helpers.** `B` (`client/ui/build.gd`) builds trees with theme
gaps and padding, so views read like their layout:
`B.card(B.pad(&"Pad20", B.hbox(&"Wide", [left, right])))`; also `B.vbox`,
`B.flow`, `B.grid(columns)`, `B.center`, `B.scroll`, `B.scrim(on_tap)`, `B.expand`, `B.width`
(dp), `B.named`. `Bind.on(view, model.changed, refresh)` keeps a connection
only while the view is in the tree. `ListView` (`client/ui/kit/list_view.gd`)
shows long lists: rows are kept per key while their item is unchanged, and
built a page (40) at a time as the list scrolls; History lists up to 500
visits this way.

**Services and state.** `Services` maps names to services so tests can swap
in fakes (`Services.provide(Services.PLACES, fake)`, then
`Services.restore`). `AppState` holds app-wide state screens read
(`AppState.in_space`, `AppState.compact` with `compact_changed`); the app
writes it, and views bind to it (`Bind.on(self, AppState.compact_changed,
set_compact)`) instead of being told.

### The app and the in-space HUD (`client/app/`, `client/hud/`)

`App` (`client/app/app.gd`, the main scene `app.tscn`)
is the composition root: it makes the runtime, avatar, presence, shell, chat
and HUD, mounts the screens and wires them, under 250 lines with no UI logic.
The rest lives in its parts:

| Part | Does |
| --- | --- |
| `AppNavigation` (`app.nav`) | start page or space, opening addresses, files and the sample, Home, Back with nothing open, OS links, the mobile-data question, the error route, the curtain |
| `HudController` (`app.hud_controller`) | HUD slots, jump button, stick hint, room notice, when touch controls show, orientation lock, camera follow, the tab strip's top inset, the status line |
| `AppCommands` (`app.commands`) | shortcuts, the ⋯ menu's and address sheet's commands, Share |
| `AppSettings` | binds the settings the app owns and calls every part's `bind_settings()` |

In-space views sit in `client/hud/`, each a view over a model:

- `BrowserShell` puts the top row together over a `SpaceModel` (the open
  space's address, title, load phase and progress, picture, Back/Forward,
  bookmark; it wraps `SpaceRuntime`): `SpaceToolbar` (the row),
  `TitlePill` (phones), `LoadingCard`, plus address suggestions and the
  `PortalCard` (over a `PortalModel`: the portal, countdown, host and why
  it paused). The app attaches the runtime to the models
  (`shell.space.attach(rt)`, `shell.portal_card.model.attach(rt)`); the
  shell itself holds no runtime.
- `ChatPanel` puts the chat together over a `ChatModel` (lines, unread,
  people, mute, the over-world setting; it wraps `PresenceSync`): `ChatLog`
  (over the world, and the input line on larger screens), `ChatComposer`
  (the phone bar), `ChatHistory` (the phone's history panel, a `ListView`),
  `PeopleSheet`. `ChatLine` makes one line's label.
- `HudLayout` places them; `RoomNotice` shows room problems over a
  `RoomModel` (the problem, its catalogue texts, the rejoin countdown).
  `HudController` tracks it on UiStack's DIALOG layer and `App` tracks the
  chat on SHEET, so Back closes them first.
- `DebugCard` is the debug menu's compact card; the full panel is the
  `debug` screen. Both read one `DebugModel` (below).

### Adding a screen

1. `python tools/build.py new-screen bookmarks [--layer SHEET|PAGE|DIALOG|MENU]`
   writes `client/screens/bookmarks/` (view and model), a route in
   `client/app/routes.gd` and `client/tests/test_bookmarks_screen.gd`.
2. Fill the model (data from `Services`, actions, `notify_changed()`), then
   the view's `build()` and `_render()` from the kit and `B`.
3. Open it from the app (usually `AppNavigation`) or a model signal with
   `Router.open(&"bookmarks")`.
4. Add a fixture state (`ScreenFixtures.STATES`) and run
   `python tools/build.py screens --update`, then `python tools/build.py lint`.

### Building a screen: use the kit

View scripts (`client/screens/`, `client/hud/`) build from the kit, not from raw Godot
controls. `UiLint` (`client/ui/gallery/ui_lint.gd`, run by
`test_ui_kit_u1.gd`) fails on these outside `client/ui/`:

| Instead of | Use |
| --- | --- |
| `LineEdit.new()` | `TextField` (bar fields: no label, `set_action`) |
| `TabBar` | `TabRow` |
| `ProgressBar` | `LinearProgress` or `ProgressRing` |
| `Label.new()` | `Text.body()`, `Text.caption()` and the other `Text` styles |
| `StyleBoxFlat.new()` | `Card`, `Thumbnail`, a theme variation, or a new kit control |
| `add_theme_*_override()` | A theme variation: `Pad16`, `SnugVBox`, `DangerLabel`... (add one in `theme_builder.gd` if none fits) |

`UiLint.ALLOWED` is empty since U4 (and `OVERRIDES_ALLOWED` in
`test_ui_kit2.gd` too): every view is built from the kit. An entry may only come back with a comment saying why the kit can't do
it, and the test fails once it is no longer needed.

Which component for what:

| You need | Use |
| --- | --- |
| A page over everything with Back | `PageStack.shared().push(title, content)` |
| A list of things to open, or a setting row | `ListRow` (`add_chevron`, `add_switch`, `add_value`, `add_trailing`; `selected` for a master list) |
| On/off, a choice of a few, a number | `ToggleRow`, `SegmentedRow`, `SliderRow` |
| Text input | `TextField` (label, help, error, `set_action`, `secret`) |
| A question before something that can't be undone | `Dialog.confirm(..., Dialog.Style.DANGER)` |
| A short "done" with maybe Undo | `Snackbar.say` |
| A problem that stays until it's fixed | `Banner` (info, warning, error; one action) |
| Nothing to show yet | `EmptyState` |
| A picture | `Thumbnail` (`fallback_icon`, `fallback_icon_color`) |
| A big icon in a tinted circle (error pages, right/wrong) | `IconDisc.of(&"check", &"good")` |
| Status next to a title, a tag on a tile | `StatusChip` (`small`), `Badge` |
| Pick one of a few pictures (avatars) | `TileGrid` of `Tile`s |
| A checklist line: tick or cross, what, value ("23 400 of 32 000") | `CheckRow.make(label, value, ok)` |
| A 3D model turning on a page (avatar import) | `ModelPreview`: `show_node(node)`, `await capture_portrait(px)` |
| Panel content by its button (not a list) | `Popover.show_at(button, content)` |
| A sheet's or panel's top row | `SheetHeader` (back, eyebrow, actions, close) |
| Keys for an action, text over the world | `KeyCap` (`for_action`), `ScrimChip` |
| Rows of short values in columns (debug pages, live state) | `DataTable.make(columns)`, `set_rows(rows)` |
| A notice from a space, not from the app | `Snackbar.from_source(space_name, text)` (at most 2 queued per space) |
| Rows under a caption title | `B.section("Appearance", rows)`; `ListView.section_of` for long lists |
| Waiting | `LinearProgress` (how far along), `ProgressRing` / `Spinner` (small waits), `Skeleton` (content loading) |
| Tabs | `TabRow` (`closable` for browser tabs) |
| A popover or bottom sheet menu | `Menu` / `MenuList`, `Sheet` (`edge` LEFT/RIGHT for full-height side panels) |
| Buttons | `IconButton`, `RoundButton`, or a `Button` with a variation: `AccentButton`, `TextButton`, `FlatButton`, `ChipButton`, `DangerButton`, `FlatDangerButton` |
| Spacing | `Pad4`...`Pad40` margins; `Flush`/`Tight`/`Snug`/`Loose`/`Roomy`/`Wide` + `VBox`/`HBox`/`HFlow` |

Then add the screen to `test_real_screens_pass_the_audit` (phone and desktop
sizes, UI size 0.8 and 1.5) and, if it has rows, to a D-pad reachability test
(`UiAudit.unreachable`).

### Checks: screen pictures and structure lint

Three CI checks keep screens from drifting (UI structure plan, bundle S0;
plan doc: https://claude.ai/artifact/W3RPp7X7D8Skuwh1tbm8oM).

**Screen pictures.** `client/tests/screens/screen_fixtures.gd` lists fixture
states: the real app opened to a screen the way a person gets there (start
page with bookmarks, history, the clear-history dialog, the menu, settings
sections, the address sheet, error pages, the HUD in a space, room notices).
`python tools/build.py screens` renders each one at phone (400x860 dp; spaces
860x400) and desktop (1280x800) size in the dark scheme; the states in
`ScreenFixtures.DEFAULTS` also in light, high contrast and UI size 1.5. Each
picture is compared with `client/tests/screens/baseline/<name>.png`; a
picture fails when more than 0.1% of its pixels changed (a pixel counts when a
channel moves more than 24 of 255, so anti-aliasing noise between Mesa
versions doesn't). `build/screens/report.html` shows baseline, new picture and
changed pixels; CI uploads it as the `screens` artifact.

- Changed a screen on purpose? Run `python tools/build.py screens --update`,
  look at the new pictures, and commit them in the same PR.
- New screen or state? Add a builder function and a line in
  `ScreenFixtures.STATES`, then `--update`.
- Variants (scheme, UI size) are written to the shot's settings file, since
  the app applies its settings when it starts.
- Pictures must not depend on the machine: 3D is off, transitions finish
  before the picture, data comes from `ScreenFixtures.SEED`, and live values
  (fps, countdowns, versions) stay out. That is why the debug panel,
  Settings > About and the portal countdown have no states.
- Baselines are plain git, not LFS (`.gitattributes`), so any session can
  update them. They are rendered with Godot's OpenGL renderer on Mesa
  (llvmpipe) under xvfb, as in CI.

**Structure lint.** `python tools/build.py lint` runs `gdlint` (gdtoolkit,
pinned in `tools/requirements.txt`, settings in `client/gdlintrc`) and two
rule sets over the scripts: `UiLint` (build from the kit, above) and
`ArchLint` (`client/ui/gallery/arch_lint.gd`). ArchLint flags views that reach
into services (`SpaceRuntime`, `Places`, `PresenceSync`, `QualityManager`,
`UserSettings`), open themselves (`Motion.show(self)`, `UiStack.track(self)`), build raw
containers or buttons, use `Color(...)` literals or `Ui.dp(<number>)` sizes,
grow past 350 lines, and kit scripts (`res://ui`) that name app classes.
Views are the scripts in `client/screens/` and `client/hud/`; models
(`*_model.gd`) and the few data files in `ArchLint.NOT_VIEWS` are not.
`client/app/` is app code: its class names, like those of views, count for
the kit rule. `ArchLint.ALLOWED` is empty since S5 (`test_arch_lint.gd`
checks that it stays so): fix the code instead of allowing it. `gdformat` is not
used: it would rewrite 114 of 147 scripts.

### Text and translation

English is the only language so far, but every string a person reads can be
translated (UI structure plan, bundle S6). Godot translates the `text`,
`placeholder_text` and `tooltip_text` of every Control when it draws them,
so most UI text needs nothing:

- **Plain literals** (`Text.title("History")`, `B.button("Clear", ...)`,
  tooltips, dialog texts, schema labels) are translated by the control.
- **Built sentences** translate the template before filling it:
  `tr("Going in %.1f s") % left`, `tr("%s · not secure") % host`,
  `tr_n("%d space", "%d spaces", n) % n`. Static functions use
  `TranslationServer.translate(...)`. Never glue a sentence with `+`
  (word order differs between languages): one template with `%s`, or named
  parts with `.format()` (`"{month} {day}"`). Each phrase is one message:
  "Left stick up", not "Left stick" + "up".
- **Data** (space titles, addresses, people's and avatars' names, key names,
  sizes, typed text, and text the code already translated and composed) is
  shown with `B.data(control)` (`auto_translate_mode` off), so a catalogue
  never "translates" a space called Settings. The kit does this itself
  where it always shows data: browser tab titles (`TabRow.data_titles`),
  menu titles and shortcut columns, address suggestions.
- **Shortcuts in tooltips** come from `Commands.tooltip(id)` or
  `B.shortcut_tip("Close", "Esc")`: the text is translated, the keys are
  not, and `Cmd` replaces `Ctrl` on macOS.
- **Developer text** stays English: logs, asserts, the HUD status line, and
  the debug screens (`StringLint.DEV_ONLY`).

Checks: `StringLint` (`client/ui/gallery/string_lint.gd`, run by `build.py
lint`) flags `%` or `.format()` on an untranslated sentence
(`untranslated_format`) and sentences joined with `+`
(`untranslated_concat`). It also builds the translation template
`client/i18n/messages.pot` (gettext; each message lists where it is used),
and lint fails while the template is stale: run `python tools/build.py
strings --update` and commit it. `test_strings.gd` renders every screen
fixture state in a test language that wraps each template message in ⟦ ⟧ and
fails on any visible text that is neither translated nor marked as data.

Adding a language later: translate `messages.pot` into
`client/i18n/<locale>.po` (Poedit, Weblate), add it under Project Settings >
Localization > Translations, and let a setting pick the locale. Text built
in code is filled when a view renders, so switching the locale while the app
runs also has to re-render the open views (not built yet: there is one
language).

## Theme and UI size

- Canvas units are dp. `Ui.apply_display_scale()` sets the root window's
  content size to its pixel size divided by `Platform.dp_scale()` (Android
  dpi/160, iOS and macOS the screen scale, Windows dpi/96), so a 48 dp
  button is about 9 mm on any screen. It runs again on resize and rotation.

- Design tokens live in `client/ui/tokens.gd` (`UiTokens`): colours for
  each scheme (dark, light, high contrast), a 4 dp spacing scale, radii,
  shadow sizes and the type scale. `ThemeBuilder` (`client/ui/theme_builder.gd`)
  turns them into a Theme. Restyling is a token or builder edit, never a
  hand edit of the theme file.
- `client/ui/theme.tres` is the builder's dark output and the project theme
  (`gui/theme/custom`), so every Control uses it with no setup. Regenerate
  it with `python tools/build.py theme`; `test_ui_kit2.gd` fails when the
  file and the builder differ.
- Sizes are dp at UI size 1.0. The `Ui` autoload (`client/ui/ui.gd`)
  rewrites the project theme's sizes from an unscaled build when the UI
  size changes (0.8x to 1.5x, `webspace/ui_scale` in `user://settings.cfg`),
  so screens need no scaling code. `Ui.set_scheme()` (Settings > Theme,
  `webspace/theme`) rebuilds the theme in another scheme; high contrast also
  outlines every surface.
- A space may set `environment.accent` (`"#rrggbb"`) in its manifest. While
  it is open the UI uses it as the accent, if it reads well on the page
  (WCAG 3:1, `UiTokens.with_accent`) and Settings > Space colours is on.
- Colours for code come from the theme's `Palette` type: `Ui.color(&"accent")`.
  Listen to `Ui.colors_changed` if you bake a colour into a node.
- Type variations: buttons `FlatButton`, `AccentButton`, `DangerButton`,
  `FlatDangerButton`, `TextButton`, `ChipButton`, `DashedButton`; labels
  `HeadingLabel`, `TitleLabel`, `MutedLabel`, `CaptionLabel`, `DangerLabel`,
  `MonoLabel`, `OutlinedLabel`; fields `AddressEdit`, `ErrorEdit`; panels
  `Card`, `ChipCard`, `Sheet`, `DialogPanel`, `ActionSheet`, `MenuPanel`,
  `Toast`, `Snackbar`, `ListRow`, `Page`, `Toolbar`.
- Spacing without overrides: `MarginContainer` variations `Pad4` to `Pad40`
  and box variations `FlushVBox`/`HBox` (0), `Tight…` (2), `Snug…` (4),
  `Loose…` (16), `Roomy…` (24), `Wide…` (32); the default separation is 8.
- Views don't add theme overrides: `test_no_new_theme_overrides_in_views`
  fails on any (`OVERRIDES_ALLOWED` is empty).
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
| `IconButton` | Icon (and optional text) button; `size_dp` draws it smaller (40 dp in the phone top row) while it still takes taps over 48 dp |
| `RoundButton` | Round thumb button that takes any finger (works while the stick is held); can hold an input action (sent as a real `InputEventAction`, so `_unhandled_input` press handlers see it) and show a badge (`badge_tone`); `diameter` is the drawn size, `touch_dp` a larger hit area. `RoundButton.pill(icon, tip, size, on_press, label)` is a capsule with the icon and a short text beside it (the Interact button); its `text` is drawn as given |
| `Card` | Tappable surface: `pressed`, and `long_pressed` on a hold or right click |
| `Sheet` | Bottom sheet on phones, side panel on desktop; content goes in `content`. `edge` pins it: `LEFT`/`RIGHT` side panels on every size (`side_width`, `UiTokens.SIDE_SHEET` for wide ones), `BOTTOM` always a bottom sheet. `fit_to = list` makes it only as tall as that control needs: a bottom sheet up to `sheet_fraction`, a side panel a floating card up to the full height (`bottom_max_width` centres a narrow bottom sheet). Its top row is a `SheetHeader` (`header`) |
| `ScrollFade` | `ScrollFade.attach(scroll)`: a soft edge at the bottom of a `ScrollContainer` while more is below, in the colour of the panel behind (`&"sheet"` by default), so a cut-off row doesn't look like the end |
| `SheetHeader` | Back arrow, eyebrow caption, title (`title_is_data()`), text actions (`add_action`), × ; signals `back`, `closed` |
| `Popover` | Any content anchored to its button: `Popover.show_at(button, content, width_dp)`; an action sheet on phones, like `Menu` |
| `KeyCap` | Keys as keycaps: `KeyCap.parse("Ctrl+T")`, `make(["Esc"])`, `for_action(&"jump")` (live binding through `InputRemap`, gamepad buttons after gamepad input) |
| `ScrimChip` | Pill over the 3D world: icon or keys plus text (`set_key(action)`, `set_keys(names)`, `as_data()`) |
| `DataTable` | Drawn rows in columns, no node per cell (cheap to refresh several times a second): columns `{title, width_dp or expand, mono, data}`, `set_rows(rows)` keeps the last `MAX_ROWS`, `highlight(i)`, `empty_text`; long cells end in "…" (v0.2 M10-C) |
| `IconDisc` | `IconDisc.of(icon, tone, diameter, icon_size)`: an icon in a disc tinted by a palette colour |
| `TileGrid`, `Tile` | Pick one: `Tile.make(id, title, tag, picture)` (round picture or coloured initial, small tag, accent ring when chosen); the grid fits columns to its width, `chosen(id)`, `selected_id`, `add_add_tile(text, hint)` → `add_pressed` |
| `CheckRow` | `CheckRow.make(label, value, ok)`: a budget or checklist line; a failed one shows a cross and its value in the danger colour (v0.2 M9.5) |
| `ModelPreview` | A model on a turntable in its own small world (at most 384 px, no shadows, drawn only while visible, still with reduced motion, drag to turn): `show_node(node)` (owns it), `frame(aabb)`, `face_front()`, `await capture_portrait(px) -> Image` (v0.2 M9.5) |
| `Toast` | `Toast.say(parent, "Link copied")`: a short note at the top |
| `Snackbar` | `Snackbar.say("Bookmark removed", "Undo", undo)`: bottom centre above the thumb cluster, queued, optional action; `urgent` replaces the current one; `from_source(space, text)` shows a space's name above its words and keeps one space from flooding the queue |
| `Dialog` | A question with up to 3 answers and an optional `TextField`: centred card on desktop, bottom sheet on phones. `Dialog.confirm(title, body, "Clear", Dialog.Style.DANGER)`; `add_content(c)` puts any Control above the actions (the shortcuts sheet: a `SheetHeader` and a scroll of `KeyCap` rows) |
| `Menu` | Actions for one thing: popover by its button on desktop, action sheet on phones. Items have icons, shortcuts, check marks, destructive style, separators (`MenuList`); `set_header(title, subtitle, picture, tint)` heads the phone action sheet |
| `MenuList` | The item column inside `Menu`; the Esc menu (MenuScreen) uses it directly. Shortcuts show as `KeyCap`s, hidden on touch |
| `ListRow` | Leading icon or avatar, title, subtitle, trailing value, chevron, switch or button; tap and long press; `set_picture(texture, path, loader, fallback, dp)` leads with a picture loaded off the main thread |
| `SuggestList` | Suggestions under a text field: `attach(edit, source)` with `source(text, limit)` returning `{text, detail, icon, value}` rows (optional `thumb` texture; `exclude` leaves one value out); Up/Down pick, Enter or a tap emits `chosen(value)` |
| `TextField` | Label, leading icon, clear button, help and error text, password show/hide, keyboard type, `submitted` on Enter. `set_action(&"send", "Send", send, true)` adds a trailing button that Enter also presses (disabled while empty with `true`); without a label it is a bar field (address bar, chat); `edit_style = &"AddressEdit"` gives the compact toolbar look; `read_only` shows selectable text with no clear button; `clear_while_editing` hides the × at rest (address bars); `set_leading_action(tip, fn)` turns the leading icon into a button (the site button), coloured by `leading_tone`. Wire either the action or `submitted`, not both: Enter runs the action |
| `Text` | Label styles `TitleLabel` (22), `SubtitleLabel` (18, a title where space is short), `HeadingLabel`, `MutedLabel`, `CaptionLabel`. `Text.title()`, `heading()`, `body()`, `muted()`, `caption()`, `danger()`, `mono()`, `line()` (one line with "…"), `wrapped()`; `body(text, true)` outlines text over the world |
| `SliderRow`, `ToggleRow`, `SegmentedRow`, `KitSwitch` | Settings rows and the switch |
| `ProgressRing`, `Spinner` | Determinate ring (`value` 0..1) or indeterminate spin; only processes while spinning and visible; slower with Reduce motion. `text` draws a short value in the middle (a countdown's seconds, v0.2 M11-A) |
| `MarkdownText` | `MarkdownText.make(md)`, `set_markdown(md)`: bold, italic, code, lists and line breaks from a space's text. The only way a space's text reaches a `RichTextLabel`: every `[` is escaped, so no BBCode gets through. `escape_markdown(value)` makes a value show as written inside Markdown (v0.2 M11-A) |
| `ChoiceButton` | `ChoiceButton.make(index, text)`: answer A to D, each with its own colour (`choice_1..4`), shape and letter, so colour is never the only cue; `state` NORMAL, CHOSEN, RIGHT (tick, thicker ring), WRONG (cross), DIMMED; `chosen(index)`; `key_hint` shows 1 to 4 (the owner handles the keys) (v0.2 M11-A) |
| `Skeleton` | Pulsing placeholder while content loads (start page thumbnails); still with Reduce motion |
| `EmptyState` | `EmptyState.make(&"history", "No spaces yet", "…", "Open the plaza")`: icon, title, line, optional action |
| `Banner` | Inline message: `Banner.make(Banner.Kind.WARNING, text, "Retry now", dismissible)`; INFO, WARNING, ERROR (theme variations `Banner*`) |
| `PersonChip` | Coloured initial plus name, `muted` icon and `speaking` ring; `PersonChip.color_for(key)` gives a stable colour per identity key |
| `Badge` | `Badge.attach(button)`: count (99+) or `dot` at the top-right corner; `tone` (accent for news, text for a plain count) and `noun` ("3 new", "3 here") |
| `TouchTooltip` | `TouchTooltip.attach(button)`: hold 500 ms on a touchscreen to see the tooltip (IconButton does this itself) |
| `SegmentedControl` | 2 to 5 options in one row (`make(["Low", "High"], 0)` or `{text, icon, tip}` dicts), `selected(i)`, `set_badge(i, n)`; stacks the options vertically when the widest no longer fits |
| `TabRow` | Tabs with an animated underline, `tab_changed(i)`, badges; scrolls sideways when the tabs don't fit. Browser tabs: `closable` (close button, middle click or Delete, `tab_close_requested(i)`), `max_tab_dp` (fixed width, "…", full title as tooltip), `set_tab(i, text, tip)`, `remove_tab(i)`, `set_tab_count(n)` to mirror a model; `set_tab_lead(i, &"dot"/&"loading", color)` puts a dot or spinner before a title |
| `LinearProgress` | Thin bar, `value` 0..1 or `indeterminate`; same properties as ProgressBar; animates only while indeterminate and visible |
| `Thumbnail` | A place's picture with rounded corners (`top_only` for card tops), `tint` behind it, `loading` shows a Skeleton (`loaded(tex)` ends it), `fallback_icon` (size `fallback_icon_dp`) when there is none, so a tinted dot with an icon is a Thumbnail too; `fit` COVER or CONTAIN. One shader pass rounds it, no clip buffer |
| `StatusChip` | `StatusChip.make("Not secure", &"lock-open", &"warn")`: icon and text on a pill tinted by a theme colour (`good`, `warn`, `danger`, `accent`, `muted`); `small` for tags |
| `PageStack` | Full-screen pages with a Back header: `PageStack.shared().push("Licences", content)`, `pop()`. Back, Esc and gamepad B pop; layer PAGE |
| `FocusRing` | `FocusRing.attach(control)`: accent ring drawn while the control has keyboard or gamepad focus (Card uses it) |

`ListRow.add_swipe_action(icon, label, action, danger)` adds actions that
show when the row is swiped left (History uses it for "Remove from
history"); keyboard and gamepad users reach the same action through the
row's long press menu.

`Haptics.tap()`, `long_press()`, `bump()` (walking into a portal) and
`mention()` (your name in chat) give short vibrations on phones
(Settings, Controls, Vibration). Buttons, cards and round buttons call them;
they do nothing on desktop or when the setting is off.

`Dialog` and `Menu` extend `Overlay`: a scrim and one panel, laid out one
frame before they animate in so wrapped text has its height.

### Touch scrolling (`TouchScroller`)

On touch screens a finger that lands on anything inside a `ScrollContainer`
(a row, button, switch or slider) and moves more than 10 dp along an axis
the container scrolls takes over the gesture: the list follows the finger,
flings on release, and the control under the finger is let go without
acting (`ui/kit/touch_scroller.gd`, one instance owned by `UiStack`).
Godot's own container only drags from the gaps between controls. Switches
(`ToggleRow`) flip on release, like buttons; a control that changes on
touch-down puts itself back in `cancel_touch()` (`SliderRow` does).
`test_touch_scroll.gd` drives it with real touch events.

### Overlays and Back (`UiStack`)

The `UiStack` autoload (`client/ui/ui_stack.gd`) knows every sheet, page,
dialog and menu, in layers: HUD, SHEET, PAGE, DIALOG, MENU, SNACKBAR.
Android Back, Esc and gamepad B close the top one (highest layer, then the
one opened last) through `UiStack.close_top()`. A tracked node needs
`is_open()` and `close()`, or `dismiss()` when closing means a choice (the
Esc menu's Resume, a dialog's Cancel). Register with
`UiStack.track(self, UiStack.Layer.SHEET)`; showing the node raises it, and
`UiStack.raise(node)` does so for nodes that open without a visibility
change. Kit overlays live in `UiStack.host(layer)`, one CanvasLayer per
layer above the HUD, inset by the safe area. Snackbars are tracked but not
closable, so Back never eats them. `UiStack.bottom_clearance` (set by the
HUD) keeps snackbars above the thumb cluster.

"Phone layout" means the viewport's short side is under 600 dp
(`Ui.is_compact()`).

### Size classes

Layouts pick by size class, never by pixel width (`UiTokens.SizeClass`):
COMPACT when the short side is under 600 dp (phones, either way up), MEDIUM
under 840 dp wide (tablets, narrow windows), EXPANDED otherwise.
`Ui.size_class()` gives the window's class, `Screen.size_class()` the
screen's own (from its size, so a screen in part of the window still picks
right), `Ui.size_class_for(dp)` any size. Example: the app menu shows its
Controls column only when EXPANDED.

### Focus, keyboard and gamepad

`UiStack.keyboard_nav` is true after a key or gamepad press and false after a
tap or click. Focus rings show only in that mode; a tap or click drops focus
again (except in text fields), so keys keep driving the space. Opening an
overlay focuses its first control (`UiStack.focus_first`), and closing it
returns focus to where it was. Every interactive kit control is
`FOCUS_ALL`; scroll containers that hold controls set `follow_focus`.
`InputActions` adds gamepad A to `ui_accept` and B to `ui_cancel`. On a
Card, Enter or A presses it and the Menu key, Shift+F10 or gamepad Y opens
its long-press menu.

### Accessibility

- Icon-only controls have an `accessibility_name` (IconButton takes it from
  its tooltip, the shortcut becomes the description); switches and sliders
  take their row title.
- The UI size starts from the OS text size until the user moves the
  slider: Android `font_scale`, Windows "Make text bigger", iOS Dynamic Type
  (`Platform.font_scale()`, clamped to 0.8 to 1.5).
- The high-contrast scheme is used when the OS asks for more contrast and
  the user has not picked a theme; Reduce motion follows the OS too.

### Kit gallery and audit

`res://ui/gallery/gallery.tscn` shows every kit control (debug builds:
Settings > About > UI kit gallery). `python tools/build.py gallery` renders
it at phone (400x860 dp) and desktop (1280x800) size, UI size 0.8 and 1.5,
in every scheme, to `build/gallery/`, and fails when `UiAudit` finds a
touch target under 48 dp, text that is clipped or off screen, a control
without an accessible name, or one keys can't focus. CI runs it and keeps
the screenshots as the `ui-gallery` artifact. GUT tests run the same audit
on the gallery and the settings screen, plus a D-pad walk through them.

`test_ui_kit_u1.gd` also audits the real screens (start page and browser
bar, the HUD in a space, the error page, settings) at both sizes and UI
sizes. `KNOWN_AUDIT` is empty since U4: any problem a screen has fails the
test.

## Motion

The `Motion` autoload (`client/ui/motion.gd`) runs every animation, so
call `Motion.show(node, Motion.Kind.RISE)` and `Motion.hide(...)` instead of
setting `visible`. Durations: fast 120 ms, standard 200 ms, slow 320 ms;
leaving runs a third shorter. Tweens touch only modulate, scale and
position, and a node inside a container is moved relative to where the
container puts it. Reduce motion (Settings, which `AppSettings` applies with
`Motion.refresh_reduce_motion()`; else the OS: Android "Remove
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
avatar and touch stick are off. The "Try a sample" card opens the plaza
bundled with the app, which needs no network.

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
Ctrl+Tab and Ctrl+Shift+Tab; the tab strip shows on larger screens (the full
desktop toolbar is M6.13, phones get tabs from the menu in M6.11).

## Phone layout and HUD

`HudLayout` (`client/hud/`) places every in-space control. Controls
register with a slot instead of anchoring themselves:

| Slot | Phone (short side under 600 dp) | Larger screens |
| --- | --- | --- |
| `TOP` | Back, a two-line title pill (lock; title over host, as wide as its text up to 300 dp) and ⋯, drawn 40 dp tall, 8 dp from the top | full toolbar and address field |
| `TOP_END` | nothing: the people count is a badge on People | people count chip |
| `BANNER` | under the top row (reconnecting banner) | same |
| `LOG` | 3 small chat lines under the top row, at most 320 dp or 40% wide | bottom left |
| `THUMB` | jump (68 dp, hit at 80) in the corner, chat to its left, people above (48 dp) | same at 80 / 56 dp, without jump on non-touch screens |
| `HINT` | stick hint, bottom left | same |

On phones the chrome fades to 25% after 4 s while you explore and comes
back on a tap on it or in the top 48 dp. It stays up while loading, on
errors, and while a sheet, the portal card or a room card is open.
`test_layout.gd` checks four screens (phone both ways, tablet, desktop):
every control takes taps over at least 48 dp (`Ui.touch_rect`, so a control drawn smaller counts by where it can be hit), inside the safe area, nothing overlapping; on phones the chat lines cover at most a quarter of the screen and the chat bar stays under 120 dp, above the keyboard.

- The ⋯ menu and a tap on the title pill open the `address` screen
  (`BrowserShell.open_address_sheet(typing)`): the address field with
  suggestions and chips for Forward, Reload, Bookmark, Share, Home and
  Settings. The chips go to `AppCommands.run` like shortcuts
  (`AddressModel.command`); `BrowserShell` greys out the ones that cannot run
  (`AddressModel.set_enabled`).
- Chat on phones (P1) is a `ChatComposer`: one bar on the on-screen
  keyboard (`Platform.keyboard_height()`) with History, the message field
  with Send, and Close, and the last 3 lines see-through above it. History
  opens the full log as a panel on the left (at most 440 dp or 55% wide),
  so the world stays in view. Larger screens keep the inline field.
- Settings > Display > Chat over the world: All messages, Mentions only or
  Off (`UserSettings.CHAT_OVERLAY`). The chat button's unread count still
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
- Chat names are bold in the person's colour (`PersonChip.color_for` of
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
  https address, which opens wsd's page with an "Open in 3D Webspace"
  button (docs/hosting.md, Shared links), so it works without the app too.
- On mobile data (`Platform.is_metered()`, Android), a space that still
  needs more than 20 MB (scene plus every chunk, minus the cache) asks
  first with its size (`SpaceRuntime.download_gate`); Settings > Storage >
  "Ask before large downloads" turns it off. Declining keeps the open space,
  or returns to the start page.
- The Android launcher icon has adaptive foreground and background layers
  and a monochrome layer for themed icons (Android 13+), drawn by
  `tools/icon/make_icons.py` into `client/icon/`.

## Settings

Settings is a screen (`client/screens/settings/`, route `settings`) drawn
from one table, `SettingsSchema` (`client/app/settings_schema.gd`). Each
entry gives a setting's key, default, section and row: TOGGLE (`ToggleRow`),
CHOICE (`SegmentedRow`), SLIDER (`SliderRow`, with a format), TEXT
(`TextField`), STORED (no row), or CUSTOM, a builder in `SettingCustomRows`
(`remap`, `cache`, `history`, `licences`...). An entry's `group` puts it
under a titled group (`B.section`): ROW_GAP between rows, GROUP_GAP between
groups. The avatar CHOICE is a `TileGrid` of portraits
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
	Settings.on(UserSettings.LOOK_SPEED, func(v: Variant) -> void: look_scale = float(v))
```

Handlers go away with the object that made them. Parts of the app have a
`bind_settings()` that `AppSettings` calls (QualityManager, MoveInput, DebugMenu,
MouseLook, ChatPanel, PortalCard, PresenceSync, CrashReporter), so tests
that build one alone don't pick up the person's settings. `AppSettings`
binds the kit's settings (theme, UI size, space colours, Reduce motion: the
kit reads no settings file) and the ones the app owns (name, avatar, camera
follows). `Settings.open(path)` switches files (the app uses
`settings_path`; tests their own) and re-applies every handler.

To add a setting: a key constant in `UserSettings`, an entry in
`SettingsSchema`, and `Settings.on(key, ...)` where it is used.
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

`DebugMenu` (`client/app/debug/debug_menu.gd`, replaces the M1.8 overlay)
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
