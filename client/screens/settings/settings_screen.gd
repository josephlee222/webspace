class_name SettingsScreen
extends Screen
## Settings. Two panes (sections on the left, the chosen one on the right) when
## there is room; on narrower screens a list of sections that drills into one
## section at a time, Back returning to the list. Every change goes through
## SettingsModel to the Settings store, which saves it and runs the handlers of
## the code that uses it.
##
## Opened from a space on a landscape phone it is a right-edge sheet over the
## world instead, drilling in place; a tap on the world beside it closes it.

## Two panes from this width (dp).
const TWO_PANE_WIDTH := 720.0
## Width of the section list in two panes (dp).
const NAV_WIDTH := 240.0
## Widest the settings column gets on big screens (dp).
const MAX_BODY_WIDTH: float = UiTokens.COLUMNS.form  # every settings page the same width
## Space taken by the page padding, and the gap beside the list (dp).
const PAGE_PAD := 32.0
const PANE_GAP := 16.0
## Section titles, in order.
# gdlint:ignore = class-variable-name
static var SECTIONS: Array:
	get:
		return SettingsSchema.section_titles()

var two_pane := false
## A right-edge sheet over the world (SettingsModel.as_side_sheet).
var side := false
## Holds the page (or sheet) background and the content.
var frame: Control
var catcher: Control
## Narrow screens: one section is open (true) or the list shows (false).
var drilled := false
var margin: MarginContainer
var close_button: IconButton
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
var identity_card: IdentityCard
var remap: RemapList
## The last confirm opened (tests).
var dialog: Dialog

var bg: Panel
var _nav_rows := {}  # title -> ListRow
var _section_titles := {}  # title -> Label
var _shown_by := {}  # toggle key -> [rows it shows]


func make_model() -> ScreenModel:
	return SettingsModel.new()


func build() -> void:
	show_kind = Motion.Kind.SLIDE_UP
	hide_kind = Motion.Kind.SLIDE_UP
	show_time = Motion.STANDARD
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	catcher = B.named(Control.new(), "Catcher")
	catcher.set_anchors_preset(Control.PRESET_FULL_RECT)
	catcher.gui_input.connect(_on_catcher_input)
	add_child(catcher)
	frame = B.named(Control.new(), "Frame")
	frame.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(frame)
	bg = Panel.new()
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(bg)
	Ui.bleed(bg)  # the page colour reaches under notches; the content doesn't
	_build()
	Bind.layout(frame, _layout)
	Bind.on(self, Ui.scale_changed, func(_s: float) -> void: _set_side(side))
	Bind.on(self, model.changed, refresh)
	Bind.on(self, Settings.changed, _on_setting_changed)
	_layout()


## Opens at args.section (a section title, or "storage" style lower case),
## or where it was; on narrow screens no section opens the list.
func enter(args: Dictionary) -> void:
	_set_side(model.as_side_sheet(get_viewport_rect().size / Ui.ui_scale))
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


func present() -> void:
	if not side:
		frame.show()
		super()
		return
	Motion.finish_now(self)
	show()
	Motion.show(frame, Motion.Kind.SIDE_RIGHT, Motion.STANDARD)


func conceal() -> void:
	if not side:
		super()
		return
	catcher.hide()
	var tween := Motion.hide(frame, Motion.Kind.SIDE_RIGHT, Motion.FAST)
	if tween:
		tween.finished.connect(func() -> void:
			if not is_open():
				hide())
	else:
		hide()


## Page or right sheet: where the frame sits, its background, whether the
## world beside it takes taps.
func _set_side(on: bool) -> void:
	side = on
	catcher.visible = on
	catcher.mouse_filter = Control.MOUSE_FILTER_STOP if on else Control.MOUSE_FILTER_IGNORE
	B.look(bg, &"Sheet" if on else &"Page")
	frame.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE if on else Control.PRESET_FULL_RECT)
	Ui.bleed(bg)  # the page colour reaches under notches; a sheet's left edge stays put
	if on:
		frame.offset_left = -Ui.dp(UiTokens.SIDE_SHEET)
		bg.offset_left = 0.0
	mouse_filter = Control.MOUSE_FILTER_IGNORE if on else Control.MOUSE_FILTER_STOP


func _on_catcher_input(event: InputEvent) -> void:
	var press := (event is InputEventMouseButton or event is InputEventScreenTouch) and event.is_pressed()
	if press and is_open():
		accept_event()
		dismiss()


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
	var was_drilled := drilled
	drilled = true
	_layout()
	body_scroll.scroll_vertical = 0
	if not two_pane:
		if was_drilled:
			reveal(body_scroll)
		else:
			turn_page(nav_scroll, body_scroll, true)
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
	if two_pane:
		reveal(nav_scroll)
	else:
		turn_page(body_scroll, nav_scroll, false)
	if _nav_rows.has(was):
		_focus_row.call_deferred(_nav_rows[was])


## Focus back on the section's row, unless the list left again meanwhile
## (a quick drill into another section: it is sliding out).
func _focus_row(row: Control) -> void:
	if is_instance_valid(row) and row.is_visible_in_tree() and row.get_focus_mode_with_override() != FOCUS_NONE:
		row.grab_focus()


## Re-reads values that change outside settings (cache size, history).
func refresh() -> void:
	if cache_row == null:
		return
	cache_row.subtitle = String.humanize_size(model.cache_bytes())
	if history_row:  # not in a browser, which has its own
		var count: int = model.history_count()
		history_row.subtitle = tr_n("%d space · bookmarks are kept", "%d spaces · bookmarks are kept", count) % count \
			if count > 0 else tr("No history yet")
		(history_row.trailing.get_node(^"ClearHistory") as Button).disabled = count == 0  # nothing to clear
	identity_card.render()


func _build() -> void:
	close_button = B.named(IconButton.make(&"chevron-left", B.shortcut_tip("Back", "Esc"), dismiss), "Close")
	head_title = B.named(Text.line("Settings", &"heading"), "Title")
	head_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	B.expand(head_title)
	nav = B.named(B.vbox(&"xxs"), "Sections")
	nav_scroll = B.scroll(nav)
	body = B.vbox(&"3xl")
	body_scroll = B.scroll(body)
	B.expand(body_scroll)
	var panes := B.hbox(&"lg", [nav_scroll, body_scroll])
	panes.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin = B.pad(&"lg", B.vbox(&"", [B.named(B.hbox(&"xs", [close_button, head_title]), "Head"), panes]))
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	frame.add_child(margin)
	for s: String in SECTIONS:
		var row := ListRow.make(s, "", model.icon(s))
		row.name = "Nav" + s.replace(" ", "")
		row.add_chevron()
		row.pressed.connect(show_section.bind(s))
		nav.add_child(row)
		_nav_rows[s] = row
		var heading := Text.title(s)
		_section_titles[s] = heading
		# One rhythm: step lg between rows, 2xl between titled groups.
		var box := B.named(B.vbox(&"2xl", [heading]), s.replace(" ", ""))
		body.add_child(box)
		sections[s] = box
		var group_rows: VBoxContainer = null
		var group := "\n"  # no group yet
		for e: Dictionary in model.rows(s):
			if e.get("group", "") != group:
				group = e.get("group", "")
				group_rows = B.vbox(&"lg")
				box.add_child(B.section(group, [group_rows]))
			_add_row(group_rows, e)


func _add_row(box: VBoxContainer, e: Dictionary) -> void:
	if e.kind == SettingsSchema.Kind.CUSTOM:
		SettingCustomRows.build(e.custom, self, box)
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


## Asks before clearing the history; there is no undo.
func confirm_clear_history() -> Dialog:
	dialog = Dialog.confirm("Clear all history?", "Recent spaces and their pictures are removed from this device. Bookmarks are kept.",
		"Clear", &"danger")
	dialog.chosen.connect(func(id: StringName, _t: String) -> void:
		if id != &"ok":
			return
		model.clear_history()
		refresh()
		Snackbar.say("History cleared", "", Callable(), Snackbar.SHORT))
	dialog.open()
	return dialog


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
	two_pane = frame.size.x >= Ui.dp(TWO_PANE_WIDTH)
	var one := two_pane or drilled  # a section shows
	nav_scroll.visible = two_pane or not drilled
	body_scroll.visible = one
	nav_scroll.custom_minimum_size.x = Ui.dp(NAV_WIDTH) if two_pane else 0.0
	nav_scroll.size_flags_horizontal = Control.SIZE_FILL if two_pane else Control.SIZE_EXPAND_FILL
	head_title.text = current if drilled and not two_pane else "Settings"
	# A sheet's list level closes (×); a drilled section goes back (‹).
	close_button.icon_name = &"x" if side and not drilled else &"chevron-left"
	for s: String in sections:  # the ones it was built with
		(sections[s] as Control).visible = s == current
		(_section_titles[s] as Control).visible = two_pane  # the header names it otherwise
		var row := _nav_rows[s] as ListRow
		row.selected = two_pane and s == current
		(row.trailing.get_node(^"Chevron") as Control).visible = not two_pane
	# Content stops at MAX_BODY_WIDTH on big screens, and the list and the
	# section sit in the middle together, like the start page (v0.3.1).
	var room := frame.size.x - Ui.dp(PAGE_PAD) - (Ui.dp(NAV_WIDTH + PANE_GAP) if two_pane else 0.0)
	var capped := room > Ui.dp(MAX_BODY_WIDTH)
	body.custom_minimum_size.x = Ui.dp(MAX_BODY_WIDTH) if capped else 0.0
	body.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN if capped else Control.SIZE_EXPAND_FILL
	var side := floorf((room - Ui.dp(MAX_BODY_WIDTH)) * 0.5) if capped else 0.0
	margin.offset_left = side
	margin.offset_right = -side
