class_name SettingsScreen
extends Screen
## Settings (plan M6.2; a Screen drawn from SettingsSchema since S2). Two
## panes (sections on the left, the chosen one on the right) when there is
## room; on narrower screens a list of sections that drills into one
## section at a time, Back returning to the list (U4). Every change goes
## through SettingsModel to the Settings store, which saves it and runs the
## handlers of the code that uses it.

## Two panes from this width (dp).
const TWO_PANE_WIDTH := 720.0
## Width of the section list in two panes (dp).
const NAV_WIDTH := 240.0
## Widest the settings column gets on big screens (dp).
const MAX_BODY_WIDTH := 760.0
## Space taken by the page padding, and the gap beside the list (dp).
const PAGE_PAD := 32.0
const PANE_GAP := 16.0
## Section titles, in order.
# gdlint:ignore = class-variable-name
static var SECTIONS: Array = SettingsSchema.section_titles()

var two_pane := false
## Narrow screens: one section is open (true) or the list shows (false).
var drilled := false
var margin: MarginContainer
var head_title: Label
var nav: VBoxContainer
var nav_scroll: ScrollContainer
var body: VBoxContainer
var body_scroll: ScrollContainer
var sections := {}  # title -> VBoxContainer
var rows := {}  # settings key -> row control (a LineEdit for text)
var current := "You"
var cache_row: ListRow
var history_row: ListRow
var identities_label: Label
var remap: RemapList
## The last confirm opened (tests).
var dialog: Dialog

var _nav_rows := {}  # title -> ListRow
var _section_titles := {}  # title -> Label
var _shown_by := {}  # toggle key -> [rows it shows]


func make_model() -> ScreenModel:
	return SettingsModel.new()


func build() -> void:
	show_kind = Motion.Kind.SLIDE_UP
	hide_kind = Motion.Kind.SLIDE_UP
	show_time = Motion.STANDARD
	mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := Panel.new()
	bg.theme_type_variation = &"Page"
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	Ui.bleed(bg)  # the page colour reaches under notches; the content doesn't
	_build()
	resized.connect(_layout)
	Bind.on(self, model.changed, refresh)
	Bind.on(self, Settings.changed, _on_setting_changed)
	_layout()


## Opens at args.section (a section title, or "storage" style lower case),
## or where it was; on narrow screens no section opens the list.
func enter(args: Dictionary) -> void:
	var section: String = args.get("section", "")
	drilled = false
	for s: String in SECTIONS:
		if s.to_lower() == section.to_lower():
			current = s
			drilled = true
	refresh()
	_layout()


func leave() -> void:
	remap.cancel()


## Back, Esc and the header's arrow: a narrow screen's open section goes
## back to the list; otherwise settings close.
func back() -> bool:
	if drilled and not two_pane:
		back_to_list()
		return true
	return false


## Shows `section`: the right pane, or its own page on narrow screens.
func show_section(section: String) -> void:
	remap.cancel()
	current = section
	drilled = true
	_layout()
	body_scroll.scroll_vertical = 0
	if not two_pane:
		reveal(body_scroll)
	UiStack.focus_first(body)


func _unhandled_key_input(event: InputEvent) -> void:
	if is_open() and event.is_action_pressed(&"ui_cancel") and UiStack.top() == self:
		dismiss()
		get_viewport().set_input_as_handled()


func back_to_list() -> void:
	remap.cancel()
	var was := current
	drilled = false
	_layout()
	reveal(nav_scroll)
	if _nav_rows.has(was):
		(_nav_rows[was] as Control).grab_focus.call_deferred()


## Re-reads values that change outside settings (cache size, history).
func refresh() -> void:
	if cache_row == null:
		return
	cache_row.subtitle = String.humanize_size(model.cache_bytes())
	var count: int = model.history_count()
	history_row.subtitle = tr_n("%d space · bookmarks are kept", "%d spaces · bookmarks are kept", count) % count
	var n: int = model.identity_count()
	identities_label.text = tr_n("Saved identities · %d server", "Saved identities · %d servers", n) % n


func _build() -> void:
	var back_button := B.named(IconButton.make(&"chevron-left", B.shortcut_tip("Back", "Esc"), dismiss), "Close")
	head_title = B.named(Text.line("Settings", &"HeadingLabel"), "Title")
	head_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	B.expand(head_title)
	nav = B.named(B.vbox(&"Tight"), "Sections")
	nav_scroll = B.scroll(nav)
	body = B.vbox(&"Wide")
	body_scroll = B.scroll(body)
	B.expand(body_scroll)
	var panes := B.hbox(&"Loose", [nav_scroll, body_scroll])
	panes.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin = B.pad(&"Pad16", B.vbox(&"", [B.named(B.hbox(&"Snug", [back_button, head_title]), "Head"), panes]))
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(margin)
	for s: String in SECTIONS:
		var row := ListRow.make(s, "", model.icon(s))
		row.name = "Nav" + s.replace(" ", "")
		row.add_chevron()
		row.pressed.connect(show_section.bind(s))
		nav.add_child(row)
		_nav_rows[s] = row
		var heading := Text.title(s)
		_section_titles[s] = heading
		var box := B.named(B.vbox(&"", [heading]), s.replace(" ", ""))
		body.add_child(box)
		sections[s] = box
		for e: Dictionary in model.rows(s):
			_add_row(box, e)


func _add_row(box: VBoxContainer, e: Dictionary) -> void:
	if e.kind == SettingsSchema.Kind.CUSTOM:
		call("_custom_" + String(e.custom), box)
		return
	var built := SettingRows.build(e, model)
	box.add_child(built.row)
	rows[e.key] = built.control
	if e.has("shown_by"):
		(built.row as Control).visible = bool(model.value(e.shown_by))
		if not _shown_by.has(e.shown_by):
			_shown_by[e.shown_by] = []
		(_shown_by[e.shown_by] as Array).append(built.row)


func _on_setting_changed(key: String, value: Variant) -> void:
	for row: Control in _shown_by.get(key, []):
		row.visible = bool(value)


func _custom_remap(box: VBoxContainer) -> void:
	remap = RemapList.new(Settings.path)
	box.add_child(remap)


func _custom_identities(box: VBoxContainer) -> void:
	identities_label = Text.muted("")
	box.add_child(identities_label)


func _custom_cache(box: VBoxContainer) -> void:
	cache_row = B.named(ListRow.make("Downloaded spaces", "", &"download"), "Cache")
	cache_row.clickable = false
	B.data(cache_row.subtitle_label)  # a size, formatted (and translated) by Godot
	box.add_child(cache_row)
	var clear := B.named(B.button("Clear", &"TextButton", Callable(), "Clear downloaded spaces"), "ClearCache") as Button
	clear.pressed.connect(func() -> void:
		clear.disabled = true
		var started: bool = model.clear_cache(func() -> void:
			clear.disabled = false
			Snackbar.say("Downloaded spaces cleared", "", Callable(), Snackbar.SHORT))
		if not started:
			clear.disabled = false)
	cache_row.add_trailing(clear)
	box.add_child(Text.wrapped("Spaces download again when you visit them. The open space is kept.", &"CaptionLabel"))


func _custom_history(box: VBoxContainer) -> void:
	history_row = B.named(ListRow.make("History", "", &"history"), "History")
	history_row.clickable = false
	box.add_child(history_row)
	history_row.add_trailing(B.named(B.button("Clear", &"FlatDangerButton", confirm_clear_history, "Clear all history"),
		"ClearHistory"))


## Asks before clearing the history; there is no undo.
func confirm_clear_history() -> Dialog:
	dialog = Dialog.confirm("Clear all history?", "Recent spaces and their pictures are removed from this device. Bookmarks are kept.",
		"Clear", Dialog.Style.DANGER)
	dialog.chosen.connect(func(id: StringName, _t: String) -> void:
		if id != &"ok":
			return
		model.clear_history()
		refresh()
		Snackbar.say("History cleared", "", Callable(), Snackbar.SHORT))
	dialog.open()
	return dialog


func _custom_version(box: VBoxContainer) -> void:
	box.add_child(Text.muted(model.version_text()))


func _custom_licences(box: VBoxContainer) -> void:
	var lic := B.named(ListRow.make("Licences", "Open-source software in this app", &"file-text"), "Licences") as ListRow
	lic.add_chevron()
	lic.pressed.connect(open_licences)
	box.add_child(lic)


func _custom_gallery(box: VBoxContainer) -> void:
	if not OS.is_debug_build():
		return
	var kit := B.named(ListRow.make("UI kit gallery", "Every control in every state (debug builds)", &"layout-grid"), "Gallery") as ListRow
	kit.add_chevron()
	kit.pressed.connect(open_gallery)
	box.add_child(kit)


## Settings > About > Licences, as a page over settings.
func open_licences() -> Control:
	var list := B.named(B.vbox(), "LicenceList") as VBoxContainer
	for entry: Array in Licences.LIST:
		var row := ListRow.make(entry[0], "%s · %s" % [entry[1], entry[2]])
		row.clickable = false
		list.add_child(row)
	return PageStack.shared().push("Licences", list)


## The kit gallery (debug builds): every control in every state.
func open_gallery() -> Control:
	return PageStack.shared().push("UI kit gallery", KitGallery.new())


## Two panes when wide; otherwise the section list or one section.
func _layout() -> void:
	if body == null:
		return
	two_pane = size.x >= Ui.dp(TWO_PANE_WIDTH)
	var one := two_pane or drilled  # a section shows
	nav_scroll.visible = two_pane or not drilled
	body_scroll.visible = one
	nav_scroll.custom_minimum_size.x = Ui.dp(NAV_WIDTH) if two_pane else 0.0
	nav_scroll.size_flags_horizontal = Control.SIZE_FILL if two_pane else Control.SIZE_EXPAND_FILL
	head_title.text = current if drilled and not two_pane else "Settings"
	for s: String in SECTIONS:
		(sections[s] as Control).visible = s == current
		(_section_titles[s] as Control).visible = two_pane  # the header names it otherwise
		var row := _nav_rows[s] as ListRow
		row.selected = two_pane and s == current
		(row.trailing.get_node(^"Chevron") as Control).visible = not two_pane
	# Content stops at MAX_BODY_WIDTH on big screens and keeps to the left.
	var room := size.x - Ui.dp(PAGE_PAD) - (Ui.dp(NAV_WIDTH + PANE_GAP) if two_pane else 0.0)
	var capped := room > Ui.dp(MAX_BODY_WIDTH)
	body.custom_minimum_size.x = Ui.dp(MAX_BODY_WIDTH) if capped else 0.0
	body.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN if capped else Control.SIZE_EXPAND_FILL
