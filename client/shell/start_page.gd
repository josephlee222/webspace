class_name StartPage
extends PanelContainer
## The page shown at launch and from Home (plan M6.10): an address field
## with suggestions, Bookmarks, Recent (the last 12 spaces) and a card for
## the bundled sample, which works offline. It is also the new-tab page.
##
## The start page only asks to open things (open_requested and friends);
## main.gd does the opening, and turns the 3D world off while this shows.

signal open_requested(address: String)
signal sample_requested
signal history_requested
signal settings_requested

const RECENT := 12

var address: LineEdit
var suggest: AddressSuggest
var bookmarks_box: VBoxContainer
var bookmarks_flow: HFlowContainer
var recent_grid: GridContainer
var recent_empty: Label
var sample_button: Button
var _column: VBoxContainer
var _scroll: ScrollContainer
var _menu: PopupMenu
var _menu_target := {}
var _dirty := true


func _init() -> void:
	theme_type_variation = &"Page"
	name = "StartPage"


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(margin)
	_column = VBoxContainer.new()
	_column.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	margin.add_child(_column)
	_build()
	resized.connect(_layout)
	Ui.scale_changed.connect(func(_s: float) -> void: _layout())
	Places.changed.connect(func() -> void:
		_dirty = true
		if is_visible_in_tree():
			refresh())
	visibility_changed.connect(func() -> void:
		if is_visible_in_tree() and _dirty:
			refresh())
	_layout()
	refresh()


func _build() -> void:
	var head := HBoxContainer.new()
	_column.add_child(head)
	var logo := TextureRect.new()
	logo.texture = Ui.icon(&"box", 30)
	logo.modulate = Ui.color(&"accent")
	logo.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	head.add_child(logo)
	var name_label := Label.new()
	name_label.theme_type_variation = &"TitleLabel"
	name_label.text = "Webspace"
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(name_label)
	var settings := IconButton.make(&"settings", "Settings (Ctrl+,)", func() -> void: settings_requested.emit())
	settings.name = "Settings"
	head.add_child(settings)

	address = LineEdit.new()
	address.name = "Address"
	address.placeholder_text = "Type a space address"
	address.right_icon = Ui.icon(&"search", 20)
	address.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_URL
	address.custom_minimum_size.y = Ui.dp(52)
	address.text_submitted.connect(_submit)
	_column.add_child(address)
	suggest = AddressSuggest.new()
	add_child(suggest)
	suggest.attach(address)
	suggest.chosen.connect(func(a: String) -> void:
		address.release_focus()
		open_requested.emit(a))

	bookmarks_box = VBoxContainer.new()
	bookmarks_box.name = "Bookmarks"
	_column.add_child(bookmarks_box)
	bookmarks_box.add_child(_section_head("Bookmarks"))
	bookmarks_flow = HFlowContainer.new()
	bookmarks_box.add_child(bookmarks_flow)

	var recent_box := VBoxContainer.new()
	recent_box.name = "Recent"
	_column.add_child(recent_box)
	var recent_head := _section_head("Recent")
	var history := Button.new()
	history.theme_type_variation = &"FlatButton"
	history.text = "History"
	history.icon = Ui.icon(&"history", 18)
	history.tooltip_text = "History (Ctrl+H)"
	history.focus_mode = Control.FOCUS_NONE
	history.pressed.connect(func() -> void: history_requested.emit())
	recent_head.add_child(history)
	recent_box.add_child(recent_head)
	recent_grid = GridContainer.new()
	recent_box.add_child(recent_grid)
	recent_empty = Label.new()
	recent_empty.theme_type_variation = &"MutedLabel"
	recent_empty.text = "Spaces you open show up here."
	recent_box.add_child(recent_empty)

	sample_button = Button.new()
	sample_button.name = "Sample"
	sample_button.theme_type_variation = &"DashedButton"
	sample_button.icon = Ui.icon(&"box", 22)
	sample_button.text = "Try a sample: Plaza · built into the app, works offline"
	sample_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	sample_button.focus_mode = Control.FOCUS_NONE
	sample_button.custom_minimum_size.y = Ui.dp(56)
	sample_button.pressed.connect(func() -> void: sample_requested.emit())
	_column.add_child(sample_button)

	_menu = PopupMenu.new()
	_menu.id_pressed.connect(_on_menu)
	add_child(_menu)


func _section_head(title: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.theme_type_variation = &"HeadingLabel"
	l.text = title
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(l)
	return row


## Rebuilds Bookmarks and Recent from Places. Cheap: at most the bookmarks
## and 12 history entries become nodes, whatever the history size.
func refresh() -> void:
	_dirty = false
	for box in [bookmarks_flow, recent_grid]:
		for c in box.get_children():
			box.remove_child(c)
			c.queue_free()
	var marks := Places.bookmarks()
	bookmarks_box.visible = not marks.is_empty()
	for b: Dictionary in marks:
		bookmarks_flow.add_child(_bookmark_chip(b))
	var recent := Places.history(RECENT)
	recent_empty.visible = recent.is_empty()
	for e: Dictionary in recent:
		recent_grid.add_child(_recent_card(e))


## Cards fade in and rise, 30 ms apart (motion spec: app start).
func appear() -> void:
	var i := 0
	for node in [bookmarks_flow, recent_grid]:
		for c in node.get_children():
			c.visible = false
			Motion.show(c, Motion.Kind.RISE, -1.0, i * 0.03)
			i += 1


func focus_address() -> void:
	address.grab_focus()


func _bookmark_chip(b: Dictionary) -> Card:
	var chip := Card.new()
	chip.theme_type_variation = &"ChipCard"
	chip.tooltip_text = b.address
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(row)
	var dot := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Places.tint(b.address)
	style.set_corner_radius_all(roundi(Ui.dp(16)))
	dot.add_theme_stylebox_override("panel", style)
	dot.custom_minimum_size = Vector2(Ui.dp(32), Ui.dp(32))
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var star := TextureRect.new()
	star.texture = Ui.icon(&"star", 15)
	star.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	star.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dot.add_child(star)
	row.add_child(dot)
	var l := Label.new()
	l.text = b.title if b.title != "" else Places.host_of(b.address)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(l)
	var target: String = b.address
	chip.pressed.connect(func() -> void: open_requested.emit(target))
	chip.long_pressed.connect(func() -> void: _open_menu(chip, {"bookmark": true, "address": target, "title": l.text}))
	return chip


func _recent_card(e: Dictionary) -> Card:
	var card := Card.new()
	card.tooltip_text = e.address
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(box)
	var picture := Panel.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Places.tint(e.address)
	style.corner_radius_top_left = roundi(Ui.dp(16))
	style.corner_radius_top_right = roundi(Ui.dp(16))
	picture.add_theme_stylebox_override("panel", style)
	picture.custom_minimum_size.y = Ui.dp(94 if Ui.is_compact(get_viewport()) else 150)
	picture.clip_contents = true
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(picture)
	var thumb := TextureRect.new()
	thumb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	picture.add_child(thumb)
	Places.load_thumbnail(e.thumbnail, func(tex: Texture2D) -> void:
		if is_instance_valid(thumb):
			thumb.texture = tex)
	var text := MarginContainer.new()
	for side in ["left", "right"]:
		text.add_theme_constant_override("margin_" + side, roundi(Ui.dp(12)))
	text.add_theme_constant_override("margin_top", roundi(Ui.dp(10)))
	text.add_theme_constant_override("margin_bottom", roundi(Ui.dp(12)))
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(text)
	var lines := VBoxContainer.new()
	lines.add_theme_constant_override("separation", 2)
	text.add_child(lines)
	var title := Label.new()
	title.text = e.title if e.title != "" else Places.host_of(e.address)
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.clip_text = true
	lines.add_child(title)
	var sub := Label.new()
	sub.theme_type_variation = &"CaptionLabel"
	sub.text = "%s · %s" % [Places.host_of(e.address), Places.when(e.last_visit)]
	sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	sub.clip_text = true
	lines.add_child(sub)
	var target: String = e.address
	card.pressed.connect(func() -> void: open_requested.emit(target))
	card.long_pressed.connect(func() -> void: _open_menu(card, {"bookmark": false, "address": target, "title": title.text}))
	return card


func _open_menu(at: Control, target: Dictionary) -> void:
	_menu_target = target
	_menu.clear()
	_menu.add_item("Open", 0)
	if target.bookmark:
		_menu.add_item("Rename", 1)
		_menu.add_item("Remove bookmark", 2)
	else:
		_menu.add_item("Remove from history", 3)
	var r := at.get_screen_transform() * Rect2(Vector2.ZERO, at.size)
	_menu.popup(Rect2i(Vector2i(r.position + Vector2(0, r.size.y)), Vector2i.ZERO))


func _on_menu(id: int) -> void:
	var a: String = _menu_target.get("address", "")
	match id:
		0:
			open_requested.emit(a)
		1:
			_rename(a, _menu_target.get("title", ""))
		2:
			Places.remove_bookmark(a)
		3:
			Places.remove_history(a)


func _rename(target: String, current: String) -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = "Rename bookmark"
	var edit := LineEdit.new()
	edit.text = current
	edit.select_all_on_focus = true
	dialog.add_child(edit)
	dialog.register_text_enter(edit)
	dialog.confirmed.connect(func() -> void:
		if edit.text.strip_edges() != "":
			Places.rename_bookmark(target, edit.text.strip_edges()))
	dialog.visibility_changed.connect(func() -> void:
		if not dialog.visible:
			dialog.queue_free())
	add_child(dialog)
	dialog.popup_centered(Vector2i(roundi(Ui.dp(360)), 0))
	edit.grab_focus()


func _submit(text: String) -> void:
	text = text.strip_edges()
	if text == "":
		return
	address.release_focus()
	suggest.close()
	open_requested.emit(text)


## One column up to 1040 dp wide, centred; 2 recent columns on phones, 4
## on larger screens.
func _layout() -> void:
	var compact := Ui.is_compact(get_viewport())
	var pad := Ui.dp(20 if compact else 40)
	var margin := _scroll.get_child(0) as MarginContainer
	for side in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, roundi(pad))
	margin.add_theme_constant_override("margin_top", roundi(Ui.dp(28 if compact else 40)))
	margin.add_theme_constant_override("margin_bottom", roundi(Ui.dp(24)))
	_column.custom_minimum_size.x = minf(maxf(size.x - pad * 2.0, 0.0), Ui.dp(1040))
	_column.add_theme_constant_override("separation", roundi(Ui.dp(22 if compact else 28)))
	recent_grid.columns = 2 if compact else 4
