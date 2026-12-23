# Client UI kit

The parts every screen shares: the theme and UI size, icons, the kit controls in `client/ui/kit/`, overlays and Back, size classes, focus, accessibility and motion.

**For:** contributors building UI with the kit, or adding a control to it.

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
  it with `python tools/build.py theme`; `test_kit_theme.gd` fails when the
  file and the builder differ.
- Sizes are dp at UI size 1.0. The `Ui` autoload (`client/ui/ui.gd`)
  rewrites the project theme's sizes from an unscaled build when the UI
  size changes (0.8x to 1.5x, `webspace/ui_scale` in `user://settings.cfg`),
  so text, padding and corners need no scaling code. Sizes and icons a screen
  gives itself follow through `B.width`, `B.height`, `B.size` and `B.icon`
  (`Follow`), and a layout that measures its room runs again through
  `Bind.layout(view, place)`. `Ui.set_scheme()` (Settings > Theme,
  `webspace/theme`) rebuilds the theme in another scheme; high contrast also
  outlines every surface.
- A space may set `environment.accent` (`"#rrggbb"`) in its manifest. While
  it is open the UI uses it as the accent, if it reads well on the page
  (WCAG 3:1, `UiTokens.with_accent`) and Settings > Space colours is on.
- Colours for code come from the theme's `Palette` type: `Ui.color(&"accent")`.
  Listen to `Ui.colors_changed` if you bake a colour into a node.
- **Tones** (0.4.0): one colour vocabulary for every kit control with a
  colour, `UiTokens.TONES`: `neutral`, `accent`, `good`, `warn`, `danger`.
  Each has five parts per scheme, read with `Ui.tone(tone, part)`: `fill` (a
  solid mark, 3:1 on the page), `on_fill` (text on it), `soft` (a tinted
  surface), `on_soft` (text on that, 4.5:1) and `text` (the tone as text or
  an icon on the page, 4.5:1). `StatusChip`, `Badge`, `IconDisc`,
  `IconImage`, `Banner`, `Dialog.add_action`, `TextField.leading_tone`, a
  pane block's `style` and `Text` all take a tone; `test_kit_tokens.gd`
  checks the contrast of every part in every scheme.
- **Text roles** (0.4.0): `Text.make(text, role, tone)`, with roles
  `display` (48, bold: one number to read at a glance), `title` (22, bold), `subtitle` (18, bold: a title where space is short),
  `heading` (15, bold), `body` (16), `small` (13, muted: secondary lines),
  `caption` (12, muted) and `mono`; `Text.wrapped()` and `Text.line()` take
  the same, `Text.outlined()` draws body, small or caption over the world,
  and `Text.style(label, role, tone)` restyles a label a control owns. The
  theme has one variation per role and tone (`UiTokens.text_type`), which
  views never name (UiLint `raw_label_variation`).
- **Buttons** (0.4.0): a look and a tone, `B.button(text, look, action,
  tone)`. Looks `filled` (the main action), `tonal` (a row of peers: the
  person card, an NPC's answers), `outline` (a second action beside a
  filled one) and `plain` (toolbars, a link-like action in accent); tones
  `neutral`, `accent`, `danger`. Shapes without a tone: `chip`,
  `round_chip` (the phone's round top-row discs), `dashed`. One look per
  row of actions, varying only the tone. `B.look_of(button, look, tone)`
  restyles one; `IconButton.set_look(look, tone)`. The theme makes one
  variation per look and tone (`UiTokens.button_type`: `TonalDangerButton`),
  which views never name (UiLint `raw_button_variation`).
- Type variations: labels by text role (above); fields
  `AddressEdit`, `ErrorEdit`; panels
  `Card`, `ChipCard` (one line: a pill), `ReadoutPanel` (lines of small text
  over the world), `Sheet`, `DialogPanel`, `ActionSheet`, `MenuPanel`,
  `Snackbar` (every `MessageCard`), `TooltipBubble`, `ListRow`, `Page`,
  `Toolbar`.
- **Spacing** (0.4.0): one scale of steps, `UiTokens.STEPS`: `none` 0, `xxs`
  2, `xs` 4, `sm` 8, `md` 12, `lg` 16, `xl` 20, `2xl` 24, `3xl` 32, `4xl` 40
  dp. Views name a step and `B` picks the theme variation:
  `B.vbox(&"md")`, `B.pad(&"lg", child)`, `B.inset(child, [&"sm", &"lg"])`,
  `B.gap(&"xl")`, and `B.spacing(box, step)` for a box a class makes itself.
  The default box gap is `sm`. UiLint `old_step_name` keeps the names before
  0.4.0 (`Pad16`, `SnugVBox`, `xxl`) out of views; `tools/ui_codemod.py`
  rewrites them.
- **Radii** (0.4.0): `RADIUS_XS` 4, `SM` 8, `MD` 12, `LG` 16, `XL` 20 and
  `FULL` (half the height: chips, pills, fields); every corner in the theme
  is one of them.
- Views don't add theme overrides: `test_no_new_theme_overrides_in_views`
  fails on any (`OVERRIDES_ALLOWED` is empty).
- Font: Varela Round with a system fallback for scripts it lacks, and a small
  symbol font (`ui/fonts/Symbols.ttf`: arrows, shapes, marks) for browsers, which
  have no system fonts. Headings
  use the same file with synthetic bold (a FontVariation), not a second font.

## Icons

Lucide SVGs live in `client/ui/icons/`, only the ones the app uses, each
imported as Keep File so the app rasterises the SVG at the exact pixel size
it is drawn at. Use `Ui.icon(&"name", size_dp)` or `IconButton.make(&"name",
"Tooltip (Shortcut)", action)`.

To add one: copy `icons/<name>.svg` from `lucide-static` (version in
VERSIONS.md), add a `<name>.svg.import` with `importer="keep"`, and add the
name to `UiIcons.NAMES`. `test_kit_icons.gd` fails if the folder and the list
differ, if code asks for an unlisted icon, or if an icon is never used.

## Kit controls (`client/ui/kit/`)

By family
(one engine and one vocabulary per job; the tests are named after the families, `test_kit_<family>.gd`):

| Family | Controls |
| --- | --- |
| Tokens | Steps, radii, tones, text roles (`UiTokens`, `Text`, `B.spacing`) |
| Buttons and tools | `B.button` looks × tones, `IconButton`, `RoundButton`, `ToolGroup` |
| Rows and fields | `FieldRow` (`ToggleRow`, `SliderRow`, `SegmentedRow`, `StepperRow`), `CheckRow`, `ListRow`, `TextField`, `TextArea`, `SuggestList` |
| Overlays | `OverlayPlacement` under `Overlay` (`Dialog`, `Menu`, `Popover`) and `Sheet` (`PaletteSheet`, pane and people sheets), `SheetHeader`, `PersonHeader` |
| Messages | `MessageCard`: `Notice` (top lane), `Snackbar` (bottom lane); `Banner` for what stays |
| Pictures | `Avatar`, `Thumbnail`, `PictureCard`, `FitGrid`, `TileGrid` / `Tile`, `IconDisc`, `IconImage`, `ModelPreview`, `QrCode` |
| Navigation | `TabRow`, `SegmentedControl`, `SectionHeader`, `ListView`, `PageStack` |
| Keys | `KeyCap`, `KeyList`, `ScrimChip` |

| Control | Use |
| --- | --- |
| `FieldRow` | One setting's row: `FieldRow.make(title, hint, control, Place.BESIDE \| BELOW)`, one rhythm for all (xxs title to hint, sm to a control below; rows lg apart in their list), at least 48 dp; a switch beside its words makes the whole row its touch target, flipping on release. `set_value(text)` puts a value on a chip beside the title. Presets: `ToggleRow`, `SliderRow` (value chip; `format` shows at once), `SegmentedRow`, `StepperRow` |
| `IconButton` | Icon (and optional text) button; `size_dp` draws it smaller (40 dp in the phone top row) while it still takes taps over 48 dp. Plain by default (`set_look`). `selected` shows a tool in use: the accent fill and a pressed state screen readers hear; the owner sets it, a press never flips it (`selected_look = &"tonal"` for something on that is not a tool, such as the bookmark star) |
| `ToolGroup` | A row or column of tools: `ToolGroup.make(vertical, labels, look)`, then `add_section(id, kind, items, fold_title)` with kinds `PICK_ONE`, `TOGGLES` or `ACTIONS` (a rule between sections); items `{id, icon, text, tip, icon_only}`. Labels `UNDER`, `BESIDE` or `NONE`; `across` for a column two wide. A press asks (`picked(id)`, `toggled(id, on)`, `pressed(id)`), the owner answers with `pick(id)` / `set_on(id, on)`; `show_tool` / `show_section` hide parts. One tab stop for the group, arrows and the D-pad along it (and out past its ends), Home and End. `folded` turns a pick-one section with a fold title into one button and a `Menu` (phones). The editor's rail and tool bar and the Build Yard's tools |
| `RoundButton` | Round thumb button that takes any finger (works while the stick is held); can hold an input action (sent as a real `InputEventAction`, so `_unhandled_input` press handlers see it) and show a badge (`badge_tone`); `diameter` is the drawn size, `touch_dp` a larger hit area. `RoundButton.pill(icon, tip, size, on_press, label)` is a capsule with the icon and a short text beside it (the Interact button); its `text` is drawn as given |
| `Card` | Tappable surface: `pressed`, and `long_pressed` on a hold or right click. A subclass with its own `_init()` calls `super()` first (ArchLint `skips_parent_init`), or it loses its focus mode and focus ring |
| `RadialMenu` | A ring of stacked icon tiles around a point (the emote wheel, v0.3): `RadialMenu.make([{icon, label}, ...])`, `open_at(global_point)` keeps every item on screen; `picked(index)`. Hold and slide: the owner feeds the held finger to `point_at()` and calls `release()`, which picks the item under it or leaves the ring open; arrows / D-pad jump to the item that way. Its owner tracks it in the MENU layer |
| `Sheet` | Bottom sheet on upright phones, side panel on desktop and on phones held sideways (`Ui.is_phone_sideways`: too short for a bottom sheet, v0.3.1); side panels start under the app's top bar (`UiStack.top_clearance`); content goes in `content`, and `footer` holds what must never scroll away (buttons). `edge` pins it: `LEFT`/`RIGHT` side panels on every size (`side_width`, `UiTokens.SIDE_SHEET` for wide ones), `BOTTOM` always a bottom sheet. `fit_to = list` makes it only as tall as that control needs: a bottom sheet up to `sheet_fraction`, a side panel a floating card up to the full height (`bottom_max_width` centres a narrow bottom sheet). Its top row is a `SheetHeader` (`header`) |
| `ScrollFade` | `ScrollFade.attach(scroll)`: a soft edge at the bottom of a `ScrollContainer` while more is below, in the colour of the panel behind (`&"sheet"` by default), so a cut-off row doesn't look like the end |
| `SheetHeader` | Back arrow, eyebrow caption, title (`title_is_data()`), text actions (`add_action`), × ; signals `back`, `closed`. A sheet overrides `_make_header()` to start with another kind |
| `PersonHeader` | A `SheetHeader` about one person or NPC (0.4.0): their `Avatar` left of their name, chips under it (`add_chip`: key tag, role, "NPC"); `show_person(name, key, portrait)`. The person card and an NPC's dialogue sheet |
| `Popover` | Any content anchored to its button: `Popover.show_at(button, content, width_dp)`; an action sheet on phones, like `Menu` |
| `KeyCap` | Keys as keycaps: `KeyCap.parse("Ctrl+T")`, `make(["Esc"])`, `for_action(&"jump")` (live binding through `InputRemap`, gamepad buttons after gamepad input) |
| `KeyList` | What each key does, as rows (0.4.0): `KeyList.make(title)`, then `add_action(label, action)` (live binding), `add_keys(label, names)`, `add_shortcut(label, "Ctrl+T")`, `add_range(label, "1", "0")`, `add_text(label, how)` for the mouse. Build keys and Keyboard shortcuts |
| `ScrimChip` | Pill over the 3D world: icon or keys plus text (`set_key(action)`, `set_keys(names)`, `as_data()`). `value` is a number in the larger world numerals, in a `tone`; `marked` outlines the one that is yours |
| `TeamMark` | A game's teams by shape as well as colour: `icon(team)` (circle, square, triangle, diamond), `over_world(colour)` (the team's colour, light enough for the dark chips over the world), `outline(team, inside)` (the shape for the ring on the ground) |
| `WorldPanel` | The same dark pill for controls over the 3D world: `WorldPanel.around(content)`, or extend it (`PaletteBar`, `CreatorToolBar`). `tall` rounds its corners for more than one row. Everything inside takes the dark theme in every scheme, so its icons and text always read; a control that draws itself reads its colours with `get_theme_color(name, &"Palette")`, not `Ui.color`, to follow it |
| `DataTable` | Drawn rows in columns, no node per cell (cheap to refresh several times a second): columns `{title, width_dp or expand, mono, data}`, `set_rows(rows)` keeps the last `MAX_ROWS`, `highlight(i)`, `empty_text`; long cells end in "…" |
| `IconDisc` | `IconDisc.of(icon, tone, diameter, icon_size)`: an icon in a disc tinted by a palette colour |
| `IconImage` | `IconImage.of(&"trophy", 32.0, &"accent")`: one icon on its own, tinted by a palette colour; an unknown name shows nothing (pane `icon` blocks) |
| `FitGrid` | `FitGrid.make(max_columns, children)`: equal cells in as many columns as its width holds, never wider than one cell asks for, so a grid can't push a page off a phone. `TileGrid` extends it |
| `QrCode` | `modules` (row by row, 1 = dark; `WebspaceIdentity.qr_code(text)`): dark on white in every theme with the border cameras need, whole pixels per module, smaller on a narrow window |
| `TileGrid`, `Tile` | Pick one: `Tile.make(id, title, tag, picture)` (ROUND: an `Avatar`, small tag) or `Tile.card(id, title, line, picture)` (CARD: a picture across the top, name and line; New space's templates) or `Tile.face(id, title, picture)` (FACE: a small picture, the name as its tooltip, for a short row). The chosen tile reads the same in all forms: accent ring, a tick in the corner, its name in the accent, and the button's pressed state. The grid fits columns to its width, `chosen(id)`, `selected_id`, `add_add_tile(text, hint)` → `add_pressed`; arrows walk in reading order and by rows |
| `CheckRow` | `CheckRow.make(label, value, ok)`: a budget or checklist line; a failed one shows a cross and its value in the danger colour |
| `ModelPreview` | A model on a turntable in its own small world (at most 384 px, no shadows, drawn only while visible, still with reduced motion, drag to turn): `show_node(node)` (owns it), `frame(aabb)`, `face_front()`, `await capture_portrait(px) -> Image` |
| `MessageCard` | The card both message lanes use (0.4.0): words, a space's name above them (`from`), an optional action, a tone icon (`accent` info, `good` check, `warn` triangle, `danger` cross; `neutral` none), a count when the same words come again ("×3"), swipe or time to leave. Views use `Notice` or `Snackbar`, not this |
| `Notice` | The top lane, under the app's top bar (`UiStack.top_clearance`) in the free area's `NoticeLane`: `Notice.say("Link copied", &"good")` for an app note, `from_source(space, text)` for a space's message, `post(text, action, on_action, duration, from, tone)` for a nudge with an action. At most `MAX_NOTICES` at once, newest in front, older ones peek out under it and wait; a new one sends the oldest away. One lane for all of them, so an app note never lands on a space's message (Toast, which this replaced, did) |
| `Snackbar` | The bottom lane: `Snackbar.say("Bookmark removed", "Undo", undo)`: bottom centre above the thumb cluster, one at a time, queued, optional action; `urgent` replaces the current one. `Snackbar.clear_all()` clears both lanes |
| `Dialog` | A question with up to 3 answers and an optional `TextField`: centred card on desktop, bottom sheet on phones. `Dialog.confirm(title, body, "Clear", &"danger")`; `add_action(id, text, tone)` with tone neutral, accent or danger; `add_content(c)` puts any Control above the actions (the shortcuts sheet: a `SheetHeader` and a scroll of `KeyCap` rows) |
| `Menu` | Actions for one thing: popover by its button on desktop, action sheet on phones. Items have icons, shortcuts, check marks, destructive style, separators (`MenuList`); `set_header(title, subtitle, picture, tint)` heads the phone action sheet. On a phone held sideways it runs down the right edge (`Overlay.side_when_sideways`), its items in one column that scrolls and the last group pinned along the bottom, with a close button; find items with `item(id)` |
| `MenuList` | The item column inside `Menu`; the Esc menu (MenuScreen) uses it directly. Shortcuts show as `KeyCap`s, hidden on touch |
| `ListRow` | Leading icon or avatar, title, subtitle, trailing value, chevron, switch or button; tap and long press; `set_picture(texture, path, loader, fallback, dp)` leads with a picture loaded off the main thread |
| `SuggestList` | Suggestions under a text field: `attach(edit, source)` with `source(text, limit)` returning `{text, detail, icon, value}` rows (optional `thumb` texture; `exclude` leaves one value out); Up/Down pick, Enter or a tap emits `chosen(value)` |
| `TextField` | Label, leading icon, clear button, help and error text, password show/hide, keyboard type, `submitted` on Enter. `set_action(&"send", "Send", send, true)` adds a trailing button that Enter also presses (disabled while empty with `true`); without a label it is a bar field (address bar, chat); `edit_style = &"AddressEdit"` gives the compact toolbar look; `read_only` shows selectable text with no clear button; `clear_while_editing` hides the × at rest (address bars); `set_leading_action(tip, fn)` turns the leading icon into a button (the site button), coloured by `leading_tone`. One submit path (0.4.0): Enter and a tap on the action both emit `submitted` and then run the action's callback, once, and do nothing while the action is disabled; wire the callback or `submitted`, not both (an error says so). `placeholder_short` is shown when `placeholder` doesn't fit (big UI size, narrow window) |
| `TextArea` | A few lines to write, for a message of one paragraph: wraps its words, stops at `max_chars` and says how many are left near the end. Enter emits `submitted`, Tab goes on to the next control. `TextArea.make(tr("What would you make?"), 200)` |
| `Text` | Labels by role and tone: `Text.make(text, &"caption", &"good")`, `line()` (one line with "…"), `wrapped()`, `outlined()` (over the world), `style(label, role, tone)`, `fit(label, room)` (as wide as its text or the room, whichever is less), `wrap_to(label, room)` (on one line where it fits, else wrapped at the room); short forms `title()`, `heading()`, `body()`, `muted()` (small), `caption()`, `danger()` (small in danger), `mono()` |
| `KitSwitch` | The on/off switch (in a `ToggleRow`) |
| `ProgressRing`, `Spinner` | Determinate ring (`value` 0..1) or indeterminate spin; only processes while spinning and visible; slower with Reduce motion. `text` draws a short value in the middle (a countdown's seconds) |
| `MarkdownText` | `MarkdownText.make(md)`, `set_markdown(md)`: bold, italic, code, lists and line breaks from a space's text. The only way a space's text reaches a `RichTextLabel`: every `[` is escaped, so no BBCode gets through. `escape_markdown(value)` makes a value show as written inside Markdown |
| `ChoiceButton` | `ChoiceButton.make(index, text)`: answer A to D, each with its own colour (`choice_1..4`), shape and letter, so colour is never the only cue; `state` NORMAL, CHOSEN, RIGHT (tick, thicker ring), WRONG (cross), DIMMED; `chosen(index)`; `key_hint` shows 1 to 4 (the owner handles the keys) |
| `Skeleton` | Pulsing placeholder while content loads (start page thumbnails); still with Reduce motion |
| `EmptyState` | `EmptyState.make(&"history", "No spaces yet", "…", "Open the plaza")`: icon, title, line, optional action |
| `Banner` | Inline message: `Banner.make(&"warn", text, "Retry now", dismissible)`; tone accent (news), warn, danger or good picks the icon and tint; `flat = true` inside a card (no shadow) |
| `Avatar` | A person as a disc (0.4.0): `Avatar.of(name, key, size_dp, portrait)`, their portrait (a built-in avatar's, an NPC's) or their initial at 45% of the disc in white over `Avatar.color_for(key)`, a stable colour per identity key. People rows, chat, the person card, settings' keys and round tiles all use it |
| `Badge` | `Badge.attach(button)`: count (99+) or `dot` at the top-right corner; `tone` (accent for news, text for a plain count) and `noun` ("3 new", "3 here"); `inside` keeps it within the button, for rows that scroll and would cut it off |
| `TouchTooltip` | `TouchTooltip.attach(button)`: hold 500 ms on a touchscreen to see the tooltip (IconButton does this itself) |
| `SegmentedControl` | 2 to 5 options in one row (`make(["Low", "High"], 0)` or `{text, icon, tip}` dicts), `selected(i)`, `set_badge(i, n)`; stacks the options vertically when the widest no longer fits |
| `RadioList` | One of a few whose names are too long for a `SegmentedControl` and worth seeing at once: `RadioList.make(["Most points when the time is up", …], 0, hints)`, `selected(i)` |
| `Stepper` | A whole number set with − and + in a rounded track (`make(low, high, start, "Carrots to buy")`), `value_changed(n)`, `set_value(n, notify)`; each button is a full 48 dp target and greys out at its end; holding a button keeps stepping, faster after a while; `by` steps of more than one, `format` for a clock or a unit; `set_interactive(false)` for a picture of one (pane steppers on the wall) |
| `RatingStars` | `RatingStars.make(5, "Rate this build")`: 3 to 5 star buttons drawn as shapes (48 dp each), `rated(n)`, `value` fills that many, hover previews with a mouse, Left/Right on a gamepad; `set_interactive(false)` for a picture of one (pane `rating` blocks on the wall) |
| `ColourSwatch`, `PaletteBar`, `PaletteSheet` | Colours to pick (the build view): a swatch draws a rounded colour, a ring when chosen and an optional number key; `PaletteBar.make(shown, swatch_dp)` (a `WorldPanel`) shows `shown` colours (keeping the chosen one in view) and a More button (`more_pressed`), and `fit(width, most, swatch_dp, numbered)` as many as a width holds; `PaletteSheet` (a `Sheet`) shows them all. Both emit `picked(index)` |
| `TabRow` | Tabs with an animated underline, `tab_changed(i)`, badges; scrolls sideways when the tabs don't fit. Browser tabs: `closable` (close button, middle click or Delete, `tab_close_requested(i)`), `max_tab_dp` (fixed width, "…", full title as tooltip), `set_tab(i, text, tip)`, `remove_tab(i)`, `set_tab_count(n)` to mirror a model; `set_tab_lead(i, &"dot"/&"loading", color)` puts a dot or spinner before a title |
| `LinearProgress` | Thin bar, `value` 0..1 or `indeterminate`; same properties as ProgressBar; animates only while indeterminate and visible |
| `Thumbnail` | A place's picture with rounded corners (`top_only` for card tops), `tint` behind it, `loading` shows a Skeleton (`loaded(tex)` ends it), `fallback_icon` (size `fallback_icon_dp`) when there is none, so a tinted dot with an icon is a Thumbnail too; `fit` COVER or CONTAIN. One shader pass rounds it, no clip buffer |
| `PictureCard` | A place as a card (0.4.0): `PictureCard.make(title, line, meta, tint)`, its picture on top (`picture`, the initial cover until it loads), `picture_dp`, the line cut with "…" first while the meta keeps its place, `meta_tone` (good for "22 here"); pressing it flies the picture into the loading card (`hero`). Start page recents and the server's spaces |
| `SectionHeader` | A section's heading row (0.4.0): `SectionHeader.make(title, count_line, action, on_action, role)`, a count line under the title, one text action with a chevron ("See all ›"), `add_trailing(c)` for other controls. `B.section` heads its groups with one in the caption role |
| `StatusChip` | `StatusChip.make("Not secure", &"lock-open", &"warn")`: icon and text on a pill tinted by a theme colour (`good`, `warn`, `danger`, `accent`, `muted`); `small` for tags |
| `TonePill` | `TonePill.make("Give that team 1 point", &"good")`: a sentence on a soft tinted pill that hugs its words and wraps when it must (a game rule's lines) |
| `PageStack` | Full-screen pages with a Back header: `PageStack.shared().push("Licences", content)`, `pop()`. Back, Esc and gamepad B pop; layer PAGE |
| `FocusRing` | `FocusRing.attach(control)`: accent ring drawn while the control has keyboard or gamepad focus (Card uses it) |

`ListRow.add_swipe_action(icon, label, action, danger)` adds actions that
show when the row is swiped left (History uses it for "Remove from
history"); keyboard and gamepad users reach the same action through the
row's long press menu.

`Haptics.tap()`, `long_press()`, `bump()` (walking into a portal) and
`mention()` (your name in chat), `tick()` (a block placed, 5 ms) and
`refuse()` ("Move closer") give short vibrations on phones
(Settings, Controls, Vibration). Buttons, cards and round buttons call them;
they do nothing on desktop or when the setting is off. They go through
`Vibrator` (`client/platform/vibrator.gd`), whose `driver` tests replace.

`Dialog`, `Menu` and `Popover` extend `Overlay`: a scrim and one panel, laid
out one frame before they animate in so wrapped text has its height.

One placement engine (0.4.0): `OverlayPlacement` works out where every
overlay's panel goes, for `Overlay` and `Sheet` alike (so `PaletteSheet`,
the pane sheet and the people list too). A form is `BOTTOM` (along the
bottom edge, past the safe area there and out to both sides when it spans
the screen; on the keyboard when it is up), `SIDE_LEFT`/`SIDE_RIGHT`
(`attached` down the whole edge on a phone held sideways, else a card
under the top bar), `CENTER` (in what the keyboard leaves) or `ANCHOR` (by
its button). Set the form and sizes, then `edges()` for the `EdgeInset`,
`room()` for the most height it may take, `rect(h)` for where it goes,
`apply(control, rect)` to pin it to its edge and `cover(rect)` for what an
open sheet takes from the free area. It is pure geometry:
`test_kit_overlays.gd` checks a table of form × screen × keyboard. The two
classes keep their APIs and share the rest too: `B.scrim(on_tap)` (in the
palette's scrim colour, after a theme change as well), Back and Esc through
`UiStack.cancel_pressed(node, event)`, swipe to close. A `Sheet`'s `fit_to`
inside a scroll counts its full height; outside one it is already in the
sheet's minimum.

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

A finger the system takes is no tap either. Android's Back swipe with
gesture navigation starts on the app, then the app gets a canceled lift;
Godot's buttons act on that lift as on any other, so the row under the
screen's edge used to open before Back closed it (Back took two swipes).
`TouchScroller` turns the canceled mouse lift into a let-go, and controls
that read fingers themselves (`Card`, `TouchControls`) skip a lift whose
`canceled` is true. New touch-reading controls do the same.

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
HUD) keeps snackbars above the thumb cluster. `UiStack.opened` and
`closed` fire when a tracked sheet, page, dialog or menu shows or hides.

### Sound (`Sfx`)

The `Sfx` autoload (`client/ui/sfx.gd`) makes two buses under
Master: `Space` (a space's own sounds, `LogicSounds`) and `Interface`.
Settings > Sound sets their volumes through `AppSettings`
(`Sfx.set_volume(bus, 0..1)`, 0 mutes) and `Sfx.mute_in_background`
silences Master while the window or app is in the background. Interface
sounds are short tones made in code, quiet and off by default: every
button taps, a tracked overlay opening or closing plays `open` / `close`,
and `Sfx.play(&"success")` is there for good news. Only the most important
sound of a frame plays (`Sfx.KINDS` priorities).

"Phone layout" means the viewport's short side is under 600 dp
(`Ui.is_compact()`).

### Layout helpers

Padding, widths and placement come from named steps, never from numbers in
a view (`UiLint` fails on a literal `custom_minimum_size` or a
`MarginContainer.new()` under `client/screens` and `client/hud`).

| Helper | Does |
| --- | --- |
| `B.inset(child, spec)` / `Inset` | Padding per side, in CSS order: `&"lg"` all sides, `[&"sm", &"lg"]` top and bottom then left and right, three or four names as in CSS. Steps are `UiTokens.STEPS` (above); they follow UI size. `B.pad(&"lg", child)` is the short form for equal sides |
| `B.column(child, width)` / `ContentColumn` | Centres its child in a column capped at `&"page"` (960 dp: start page, lists), `&"form"` (680 dp: settings, forms) or `&"narrow"` (480 dp: short dialogs, empty states), `UiTokens.COLUMNS`, with a gutter of 16, 24 or 32 dp per size class (`UiTokens.GUTTERS`) |
| `B.align(c, h, v)` | Keeps `c` at its own size at `&"start"`, `&"center"` or `&"end"` of its slot (or `&"fill"`), in boxes, grids and `Stack` |
| `B.spacer()` | Takes what is left in a row or column, pushing what follows to the far end |
| `B.gap(step)` | A fixed gap of one step, for the one place a box's own gap isn't right |
| `B.stack(children)` / `Stack` | Children on top of each other, the last on top: a badge over a picture, a placeholder over a card |
| `B.aspect(child, ratio)` | Keeps `child` at `ratio` (width / height), as large as fits, centred |
| `B.split(a, b, share)` / `Split` | Side by side when the split itself is at least 600 dp wide (`UiTokens.SPLIT_MIN`, or `min_dp`), stacked below; `share` is the first part's share of the width |
| `B.by_size(compact, medium, expanded)` / `SizeSwitch` | One child per size class, the others hidden (their state is kept); a missing one falls back to the smaller class |

The kit gallery's Layout section shows each one at both UI sizes.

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
touch target under 48 dp, text that is clipped, off screen or past its
panel's rounded corners, a control
without an accessible name, one keys can't focus, or text under 4.5:1 (an
icon alone: 3:1) against what is drawn behind it (`UiAudit.contrast`). CI runs it and keeps
the screenshots as the `ui-gallery` artifact. GUT tests run the same audit
on the gallery and the settings screen, plus a D-pad walk through them.

`test_kit_gallery.gd` keeps the gallery whole: every script in
`client/ui/kit` whose class is a Control must have an instance in the
gallery, or open from one of its Overlays buttons, so a new control fails
the test until it gets an example (helpers that are not Controls are
skipped by their type; no list to keep).

`test_screen_audit.gd` also audits the real screens (start page and browser
bar, the HUD in a space, the error page, settings) at both sizes and UI
sizes. `KNOWN_AUDIT` is empty: any problem a screen has fails the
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

Easing (`Motion.Ease`): things that enter use EMPHASIZED (ease-out quint),
things that leave EXIT (ease-in cubic), fades STANDARD (ease-out cubic), and
bottom and side sheets a light SPRING (about 3% past their place, then
still). `Motion.curve(ease, t)` gives the eased value.

| Call | What it does |
|---|---|
| `Motion.page(from, to, forward)` | Page push and pop: phones slide by the page's width (the page left behind drifts 30% the other way); bigger screens cross-fade with an 8 dp shift. Either may be null (a PageStack page). Settings' drill-down (`Screen.turn_page`) and `PageStack` use it |
| `Motion.crossfade(from, to, time, shift)` | Same place, with an optional shift in dp (TabRow content moves 16 dp towards the picked tab) |
| `Motion.stagger(items, kind)` | Items arrive 30 ms apart (only the first 8 get their own delay); they go transparent, not hidden, so the layout holds. Start page cards, history rows, menu items |
| `Motion.press(node, pulse)` | Cards and buttons dip to 97% and spring back; round thumb buttons (`pulse`) swell once |
| `Motion.hero_from(picture)` / `hero_to(picture)` | A start page card's picture flies into the loading card (a throwaway Thumbnail moved by position and scale) |
| `Motion.count(label, from, to, format)` | A number ticks to its new value over 400 ms |
| `Motion.burst(at)` | 12 coloured dots (`Burst`, one GPUParticles2D) at a canvas point: a right quiz answer |
| `Motion.drag(node, shift)`, `settle(node, shift)`, `hide_to(node, shift)` | Follow a finger, spring back, or slide out from where the finger left it (`DragDismiss`) |

A part leaving a container (a drill-down's list) is lifted out of the layout
while it slides (`top_level`, no taps or focus), so the container lays out
what stays at once and the screen audit skips it.

Drag to dismiss: `TouchScroller` hands a finger that moves towards a node's
`drag_close_direction()` to that node (`drag_moved`, `drag_released`);
`Sheet`, `Snackbar`, `Notice` and the phone forms of `Overlay` (a `Dialog`
or `Menu` as an action sheet swipes down, down the side it swipes right)
implement them with `DragDismiss`. Past 30% of its
size or on a fling (600 dp/s) it closes, else it springs back. A list inside
a bottom sheet scrolls up to its top before the sheet moves. Back and the
close button still work.

Bursts, hero flights and staggers are off with Reduce motion. Tests hold the
clock with `Motion.manual = true` and move it with `Motion.step(seconds)`;
`build.py screens --motion` does the same to draw each transition in
`ScreenFixtures.MOTIONS` as a strip of 6 frames 40 ms apart, compared like any
other baseline (`motion-*.png`).

## See also

- [ui.md](ui.md): the recipe every view follows, and the checks that enforce it
- [ui-screens.md](ui-screens.md): the screens built from these parts
