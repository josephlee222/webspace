# Client UI: the recipe

How every piece of the app's UI is built: a view over a model, opened by the router or its owner, made from `B` and the kit, checked by pictures and lint.

**For:** contributors who add or change a screen, a HUD view or a kit control.

## The recipe

New UI follows these rules; `python tools/build.py lint` and the GUT suite
check them, with no exceptions left (every allow-list is empty).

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

`client/shell/` no longer exists: its parts live in the folders above.

### Screens and the router (`client/app/`, `client/screens/`)

Menus, sheets and pages that open over the app are **screens**. Each lives in `client/screens/<name>/` as two scripts:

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
`B.card(B.pad(&"xl", B.hbox(&"3xl", [left, right])))` (gaps and padding are spacing steps, `UiTokens.STEPS`); also `B.vbox`, `B.spacing`,
`B.flow`, `B.wrap_row` (a row shared like `B.hbox` that wraps when its children don't fit), `B.grid(columns)`, `B.center`, `B.scroll`, `B.scrim(on_tap)`, `B.expand`, `B.width`
(dp), `B.named`, and the layout helpers of v0.3 (table in
[ui-kit.md](ui-kit.md#layout-helpers)): `B.inset`, `B.column`, `B.align`,
`B.spacer`, `B.gap`, `B.stack`, `B.aspect`, `B.split`, `B.by_size`.
Where a layout has to measure its room, `Bind.layout(self, _place)` runs it on
every resize and every change of UI size. `Bind.on(view, model.changed, refresh)` keeps a connection
only while the view is in the tree. Godot keeps one connection per signal and
method whatever arguments are bound, so connecting `model.changed` to
`_on_change.bind(a)` and then `.bind(b)` leaves `b` out: when several things
follow one model, connect each one's own method (as `PaneSurface.follow` does).
`ListView` (`client/ui/kit/list_view.gd`)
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

#### The free area

Over a space, things that come and go (notices, the interact prompt, a
pane's reopen pill) go in the **free area**: the screen less the top bar,
any open side panel and any bottom sheet (0.4.0). `UiStack.free_area(size)`
returns it; nothing else decides where these go.

- A `Sheet` reports what it covers while it is open (`UiStack.cover`, a side
  panel its width plus a margin each side, a bottom sheet its height) and
  gives it back the moment it starts closing. Something else that takes an
  edge for a while does the same and calls `UiStack.uncover` when done.
- **Notices** (`Snackbar.notice`, `Snackbar.from_source`) stack in the free
  area's top lane (`NoticeLane`). `HudLayout` publishes (`HudLane`) where the lane
  starts (`UiStack.notice_top`: the phone's top row, so a notice can sit
  beside Back, the title and ⋯; under the toolbar band on larger screens)
  and what is in it (`UiStack.notice_blockers`: the bar's buttons, the
  people chip, a game's score bar and stat chips, the reconnect banner). A
  notice takes the widest clear span of a row, or the next row down where that
  would wrap it to twice its height or more, and lines up with
  the HUD there (the start of the span; centred when the lane is empty).
  The newest shows in front and older ones wait behind it as card edges
  (their time stands still until they come forward); the same words from
  the same source again count up on the card ("×3").
- **Prompts** (the interact chip) centre low in the free area.
- **Pills** registered with `HudLayout.register_above_thumb` sit in a row
  above the thumb cluster, right to left, wrapping to a row above.
- Bottom snackbars centre in the free area, above the thumb cluster and any
  bottom sheet.
- The **thumb cluster** (jump in the corner, chat, people and emotes around
  it) stays in the screen's bottom right; side panels open over it.

#### Text over the world

- **Name tags** (`NameTag`): the name and a second line (a role, or "NPC ·
  Talk" for an NPC) on one dark rounded card, drawn over the world so walls
  never cut them. They fade out from 10 to 14 m from the camera, except for
  someone who spoke in the last 30 s, and `TagStack` lifts a tag that would
  overlap a nearer one on screen. In a game with teams the second line is the
  person's team, with its mark in the team's colour and the words in white.
- **Chat lines** over the world each sit on their own backing (the theme's
  `ChatLineBacking`, a bubble's dark card at 70%), as wide as their words,
  a little lighter at night.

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
`test_screen_audit.gd`) fails on these outside `client/ui/`:

| Instead of | Use |
| --- | --- |
| `LineEdit.new()` | `TextField` (bar fields: no label, `set_action`) |
| `TabBar` | `TabRow` |
| `ProgressBar` | `LinearProgress` or `ProgressRing` |
| `Label.new()` | `Text.body()`, `Text.caption()` and the other `Text` styles |
| `StyleBoxFlat.new()` | `Card`, `Thumbnail`, a theme variation, or a new kit control |
| `x.custom_minimum_size.y = Ui.dp(H_DP)` | `B.height(x, H_DP)` (`B.width`, `B.size`): it follows the UI size; set by hand it keeps the size it was made at |
| `button.icon = Ui.icon(&"plus", 18)` | `B.icon(button, &"plus", 18)`, on a `Button` or a `TextureRect` |
| `x.theme_type_variation = &"Page"` | `B.card(child, &"Page")`, `B.look(x, &"Page")`: a name the theme lacks is an error |
| `add_theme_*_override()` | A spacing step (`B.pad(&"lg", c)`, `B.vbox(&"xs")`), a text role and tone (`Text.make(t, &"small", &"danger")`), a tone on the control, or a theme variation (add one in `theme_builder.gd` if none fits) |

`UiLint.ALLOWED` is empty (and `OVERRIDES_ALLOWED` in `test_kit_theme.gd` too):
every view is built from the kit. An entry may only come back with a comment
saying why the kit can't do it, and the test fails once it is no longer needed.

Which component for what:

| You need | Use |
| --- | --- |
| A page over everything with Back | `PageStack.shared().push(title, content)` |
| A list of things to open, or a setting row | `ListRow` (`add_chevron`, `add_switch`, `add_value`, `add_trailing`; `selected` for a master list) |
| On/off, a choice of a few, a number | `ToggleRow`, `SegmentedRow`, `SliderRow`, `StepperRow`; any other control in a setting's row: `FieldRow.make(title, hint, control)` |
| Text input | `TextField` (label, help, error, `set_action`, `secret`) |
| A question before something that can't be undone | `Dialog.confirm(..., &"danger")` |
| A short "done" with maybe Undo | `Snackbar.say` (the bottom lane) |
| A short note from the app ("Link copied"), a nudge about the space | `Notice.say(text, tone)`, `Notice.post(text, action, on_action)` (the top lane, under the bar) |
| A problem that stays until it's fixed | `Banner` (tone accent, warn, danger or good; one action) |
| Nothing to show yet | `EmptyState` |
| A picture | `Thumbnail` (`fallback_icon`, `fallback_icon_color`) |
| A person (or NPC) | `Avatar.of(name, key, size_dp, portrait)`; `PersonHeader` heading a sheet about them |
| A place as a card with its picture | `PictureCard.make(title, line, meta, tint)` |
| A section's heading with a count or See all | `SectionHeader.make(title, count_line, action, on_action)` |
| A big icon in a tinted circle (error pages, right/wrong) | `IconDisc.of(&"check", &"good")` |
| Status next to a title, a tag on a tile | `StatusChip` (`small`), `Badge` |
| Pick one of a few pictures (avatars, templates) | `TileGrid` of `Tile.make` (round) or `Tile.card` (picture across the top) |
| Equal cells in as many columns as fit (words, picks) | `FitGrid.make(max_columns, children)`; `TileGrid` is one |
| A row of buttons that may be too wide on a phone | `B.wrap_row(&"sm", buttons)` |
| A checklist line: tick or cross, what, value ("23 400 of 32 000") | `CheckRow.make(label, value, ok)` |
| A 3D model turning on a page (avatar import) | `ModelPreview`: `show_node(node)`, `await capture_portrait(px)` |
| Panel content by its button (not a list) | `Popover.show_at(button, content)` |
| A sheet's or panel's top row | `SheetHeader` (back, eyebrow, actions, close) |
| Keys for an action, text over the world | `KeyCap` (`for_action`), `ScrimChip` |
| Controls over the world | `WorldPanel.around(content)`: dark in every theme |
| A list of what each key does | `KeyList` (`add_action` for live bindings, `add_keys`, `add_shortcut`, `add_range`, `add_text`) |
| Rows of short values in columns (debug pages, live state) | `DataTable.make(columns)`, `set_rows(rows)` |
| A notice from a space, not from the app | `Notice.from_source(space_name, text)` (the space's name above it; at most 3 notices, the oldest leaves) |
| Rows under a caption title | `B.section("Appearance", rows)`; `ListView.section_of` for long lists |
| Waiting | `LinearProgress` (how far along), `ProgressRing` / `Spinner` (small waits), `Skeleton` (content loading) |
| Tabs | `TabRow` (`closable` for browser tabs) |
| A popover or bottom sheet menu | `Menu` / `MenuList`, `Sheet` (`edge` LEFT/RIGHT for full-height side panels) |
| A sheet with a list that can outgrow the screen | `Sheet.add_scroll_body(pinned)`: the rows scroll under pinned ones (search, tabs) and the sheet is only as tall as they need; `top_gap` / `edge_gap` keep a side sheet clear of a screen's own bars. Sheets and `Dialog`s stand on the on-screen keyboard by themselves (`UiStack.keyboard`), and a dialog's text scrolls while its answers stay in view |
| A panel attached to a screen edge (a top sheet) | `EdgeInset.wrap(content, EdgeInset.TOP \| ...)` inside it: grow the panel by `insets` past the safe area, its contents stay inside (bottom `Sheet`s and phone `Menu`/`Dialog` sheets already do this) |
| Buttons | `B.button(text, look, action, tone)`: looks filled, tonal, outline, plain (shapes chip, round_chip, dashed); tones neutral, accent, danger; one look per row of actions. `IconButton` (`set_look`, `selected`), `RoundButton` |
| Tools (one in use, toggles) | `ToolGroup`: sections pick-one, toggles, actions; one tab stop with arrows inside; `folded` for phones |
| Spacing | Steps `none`, `xxs`, `xs`, `sm`, `md`, `lg`, `xl`, `2xl`, `3xl`, `4xl`: `B.vbox(&"md")`, `B.pad(&"lg", c)`, `B.inset(c, [&"sm", &"lg"])`, `B.spacing(box, step)` |
| Text | `Text.make(text, role, tone)`: roles title, subtitle, heading, body, small, caption, mono; tones neutral, accent, good, warn, danger |
| Colour on a control | A tone: `StatusChip.make(text, icon, &"warn")`, `Ui.tone(&"good", &"soft")` in a kit control's drawing |

Then add the screen to `test_real_screens_pass_the_audit` (phone and desktop
sizes, UI size 0.8 and 1.5) and, if it has rows, to a D-pad reachability test
(`UiAudit.unreachable`).

### Checks: screen pictures and structure lint

Three CI checks keep screens from drifting.

**Screen pictures.** `client/tests/screens/screen_fixtures.gd` lists fixture
states: the real app opened to a screen the way a person gets there (start
page with bookmarks, history, the clear-history dialog, the menu, settings
sections, the address sheet, error pages, the HUD in a space, room notices).
`python tools/build.py screens` renders each one at phone (400x860 dp; spaces
860x400) and desktop (1280x800) size in the dark scheme; the states in
`ScreenFixtures.DEFAULTS` also in light, high contrast and UI size 1.5, and
those in `ScreenFixtures.LIGHT` (panels over the world, a game sheet) in light.
Every phone state is taken at UI size 1.5 as well, where screens overflow
first; those outside `DEFAULTS` are only audited, without a baseline.
`UiAudit` runs on every picture (contrast, and controls off the screen that no
scroll brings back), and any problem fails the check: a new baseline doesn't
help, fix the screen. The dark phone picture's screen is then resized to 1.5
while it is open and compared with the one opened at 1.5: a part that kept
its old size is a problem too (`ScreenFixtures.RESIZE_SKIP` names the few
states that open scrolled to a place, with the reason). Each picture is compared with `client/tests/screens/baseline/<name>.png`; a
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
- Each state starts from the same input mode (touch on phone sizes, the
  mouse otherwise; set `InputMode.current` in the fixture for another), so a
  picture never depends on the state before it. CI renders the states in 3
  processes (`screens --shards 3`), each taking every third state.
- Motion strips: `python tools/build.py screens --motion` draws each
  transition in `ScreenFixtures.MOTIONS` (a settings drill, a page push, a
  sheet, a menu, a snackbar, the start page cards) as 6 frames with Motion's
  clock held, and compares them with `motion-*.png`; `--update` rewrites
  them. Add a transition there when you add one.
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
grow past 350 lines, and kit scripts (`res://ui`) that name app classes. In
every UI script (views, app and kit), a subclass of one of our classes that
has its own `_init()` must call `super()` first: Godot does not run the
parent's `_init()` for it. No app script waits for a worker task with
`WorkerThreadPool.wait_for_task_completion`: `Workers.wait()`
(`client/runtime/workers.gd`) keeps rendering calls from other threads going,
where a plain wait can freeze the app for good.
Views are the scripts in `client/screens/` and `client/hud/`; models
(`*_model.gd`) and the few data files in `ArchLint.NOT_VIEWS` are not.
`client/app/` is app code: its class names, like those of views, count for
the kit rule. `ArchLint.ALLOWED` is empty (`test_arch_lint.gd`
checks that it stays so): fix the code instead of allowing it. `gdformat` is not
used: it would rewrite 114 of 147 scripts.

### Text and translation

English is the only language so far, but every string a person reads can be
translated. Godot translates the `text`,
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

## See also

- [ui-kit.md](ui-kit.md): the theme, icons, every kit control, overlays, focus, accessibility and motion
- [ui-screens.md](ui-screens.md): what each screen does (places, start page, tabs, phone HUD, settings, errors, desktop, debug menu)
- [android-testing.md](android-testing.md): the checks on real phones before a release
