class_name StartPage
extends PanelContainer
## The page shown at launch and from Home (plan M6.10): an address field
## with suggestions, Bookmarks, Recent (the last 12 spaces) and a card for
## the bundled sample, which works offline. It is also the new-tab page.
##
## The start page only asks to open things (open_requested and friends);
## main.gd does the opening, and turns the 3D world off while this shows.
## Built from the UI kit (U2): TextField, Card, Thumbnail, theme spacing.

signal open_requested(address: String)
signal sample_requested
signal history_requested
signal settings_requested

const RECENT := 12
## Bookmark dot size, dp.
const DOT_DP := 32.0

var address: TextField
var suggest: AddressSuggest
var history_button: IconButton
var bookmarks_box: VBoxContainer
var bookmarks_flow: HFlowContainer
var recent_grid: GridContainer
var recent_empty: EmptyState
var sample_button: Button
var _column: VBoxContainer
var _margin: MarginContainer
var logo: TextureRect
var _scroll: ScrollContainer
## The open card menu (a popover or action sheet), if any.
var menu: Menu
var _dirty := true


func _init() -> void:
	theme_type_variation = &"Page"
	name = "StartPage"


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)
	_margin = MarginContainer.new()
	_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_margin)
	_column = VBoxContainer.new()
	_column.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_margin.add_child(_column)
	_build()
	resized.connect(_layout)
	if get_parent_control():
		get_parent_control().resized.connect(_layout)
	else:
		get_viewport().size_changed.connect(_layout)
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
	logo = TextureRect.new()
	logo.texture = Ui.icon(&"box", 30)
	logo.modulate = Ui.color(&"accent")
	Ui.colors_changed.connect(_on_colors_changed)
	logo.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	head.add_child(logo)
	var name_label := Text.title("Webspace")
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(name_label)
	var settings := IconButton.make(&"settings", "Settings (Ctrl+,)", func() -> void: settings_requested.emit())
	settings.name = "Settings"
	head.add_child(settings)

	address = TextField.new()
	address.name = "Address"
	address.placeholder = "Type a space address"
	address.leading_icon = &"search"
	address.edit.accessibility_name = "Address"
	address.keyboard = TextField.KEYBOARD_URL
	# The arrow and Enter both open what is typed.
	address.set_action(&"chevron-right", "Open", func() -> void: _submit(address.text), true)
	_column.add_child(address)
	suggest = AddressSuggest.new()
	add_child(suggest)
	suggest.attach(address.edit)
	suggest.chosen.connect(func(a: String) -> void:
		address.edit.release_focus()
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
	history_button = IconButton.make(&"history", "History (Ctrl+H)", func() -> void: history_requested.emit(), "History")
	history_button.name = "History"
	recent_head.add_child(history_button)
	recent_box.add_child(recent_head)
	recent_grid = GridContainer.new()
	recent_box.add_child(recent_grid)
	recent_empty = EmptyState.make(&"history", "No spaces yet", "Spaces you open show up here, with a picture of where you were.")
	recent_box.add_child(recent_empty)

	sample_button = Button.new()
	sample_button.name = "Sample"
	sample_button.theme_type_variation = &"DashedButton"
	sample_button.icon = Ui.icon(&"box", 22)
	sample_button.text = "Try a sample: Plaza · built into the app, works offline"
	sample_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	# Wraps on narrow screens instead of holding the whole page wide.
	sample_button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sample_button.focus_mode = Control.FOCUS_ALL
	sample_button.custom_minimum_size.y = Ui.dp(56)
	sample_button.pressed.connect(func() -> void: sample_requested.emit())
	_column.add_child(sample_button)


func _section_head(title: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	var l := Text.heading(title)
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
	address.edit.grab_focus()


func _bookmark_chip(b: Dictionary) -> Card:
	var chip := Card.new()
	chip.theme_type_variation = &"ChipCard"
	chip.tooltip_text = b.address
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(row)
	# A round dot in the space's colour with a star (a Thumbnail with no
	# picture: one rounded draw, no stylebox).
	var dot := Thumbnail.make(Places.tint(b.address), DOT_DP * 0.5)
	dot.name = "Dot"
	dot.fallback_icon = &"star"
	dot.fallback_icon_dp = 15.0
	dot.custom_minimum_size = Vector2(Ui.dp(DOT_DP), Ui.dp(DOT_DP))
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(dot)
	var l := Text.body(b.title if b.title != "" else Places.host_of(b.address))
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
	box.theme_type_variation = &"FlushVBox"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(box)
	# The picture on top of the card, in the space's colour until it
	# decodes (on a worker thread), with a pulsing placeholder meanwhile.
	var picture := Thumbnail.make(Places.tint(e.address))
	picture.name = "Picture"
	picture.top_only = true
	picture.custom_minimum_size.y = Ui.dp(94 if Ui.is_compact(get_viewport()) else 150)
	picture.loading = e.thumbnail != ""
	box.add_child(picture)
	Places.load_thumbnail(e.thumbnail, func(tex: Texture2D) -> void:
		if is_instance_valid(picture):
			picture.loading = false
			picture.texture = tex)
	var text := MarginContainer.new()
	text.theme_type_variation = &"Pad12"
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(text)
	var lines := VBoxContainer.new()
	lines.theme_type_variation = &"TightVBox"
	text.add_child(lines)
	var title := Text.line(e.title if e.title != "" else Places.host_of(e.address))
	lines.add_child(title)
	lines.add_child(Text.line("%s · %s" % [Places.host_of(e.address), Places.when(e.last_visit)], &"CaptionLabel"))
	var target: String = e.address
	card.pressed.connect(func() -> void: open_requested.emit(target))
	card.long_pressed.connect(func() -> void: _open_menu(card, {"bookmark": false, "address": target, "title": title.text}))
	return card


## The card menu: Open, then Rename and Remove for bookmarks or Remove for
## recent spaces. A popover on desktop, an action sheet on phones.
func _open_menu(at: Control, target: Dictionary) -> void:
	var items: Array = [{id = &"open", text = "Open", icon = &"external-link"}]
	if target.bookmark:
		items.append({id = &"rename", text = "Rename", icon = &"pencil"})
		items.append({id = &"remove_bookmark", text = "Remove bookmark", icon = &"star-off", destructive = true})
	else:
		items.append({id = &"remove_history", text = "Remove from history", icon = &"trash-2", destructive = true})
	menu = Menu.make(items, target.title)
	menu.picked.connect(_on_menu.bind(target))
	menu.open_at(at)


func _on_menu(id: StringName, target: Dictionary) -> void:
	var a: String = target.get("address", "")
	var t: String = target.get("title", "")
	match id:
		&"open":
			open_requested.emit(a)
		&"rename":
			rename(a, t)
		&"remove_bookmark":
			Places.remove_bookmark(a)
			Snackbar.say("Bookmark removed", "Undo", func() -> void:
				if not Places.is_bookmarked(a):
					Places.toggle_bookmark(a, t))
		&"remove_history":
			Places.remove_history(a)
			Snackbar.say("Removed from history", "", Callable(), Snackbar.SHORT)


## Asks for a bookmark's new name.
func rename(target: String, current: String) -> Dialog:
	var d := Dialog.make("Rename bookmark")
	d.add_field("", current, "Name")
	d.add_action(Dialog.CANCEL, "Cancel")
	d.add_action(&"save", "Save", Dialog.Style.ACCENT)
	d.chosen.connect(func(id: StringName, text: String) -> void:
		if id == &"save" and text.strip_edges() != "":
			Places.rename_bookmark(target, text.strip_edges()))
	d.open()
	return d


func _submit(text: String) -> void:
	text = text.strip_edges()
	if text == "":
		return
	address.edit.release_focus()
	suggest.close()
	open_requested.emit(text)


## One column up to 1040 dp wide, centred; 2 recent columns on phones and
## narrow windows, 4 otherwise.
func _layout() -> void:
	var compact := Ui.is_compact(get_viewport())
	var pad := Ui.dp(20 if compact else 40)
	_margin.theme_type_variation = &"Pad20" if compact else &"Pad40"
	_column.theme_type_variation = &"RoomyVBox" if compact else &"WideVBox"
	# The parent's width, not our own: our minimum width is the column's, so
	# after a rotation to portrait our size would still be the old width.
	var width := get_parent_area_size().x
	_column.custom_minimum_size.x = minf(maxf(width - pad * 2.0, 0.0), Ui.dp(1040))
	# Columns follow the width we get (a narrow desktop window or a split
	# screen is not "compact" but still has no room for 4 cards).
	recent_grid.columns = 2 if compact or width < Ui.dp(640) else 4


func _on_colors_changed() -> void:
	logo.modulate = Ui.color(&"accent")
