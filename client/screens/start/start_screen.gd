class_name StartScreen
extends Screen
## The page shown at launch and from Home (plan M6.10; a Screen since S3):
## an address field with suggestions, Bookmarks, Recent (the last 12
## spaces) and a card for the bundled sample, which works offline. It is
## also the new-tab page.
##
## It only asks to open things (StartModel's signals); main does the
## opening, and turns the 3D world off while this shows. Route "start" sits
## in the HUD layer and is not closable: Back from here leaves the app.

## Bookmark dot, recent card pictures and the sample button, dp.
const DOT_DP := 32.0
const PICTURE_DP := 150.0
const PICTURE_COMPACT_DP := 94.0
const SAMPLE_DP := 56.0
## The column's widest, the page padding, and the width under which Recent
## shows 2 columns instead of 4, dp.
const COLUMN_DP := 1040.0
const PAD_DP := 40.0
const PAD_COMPACT_DP := 20.0
const NARROW_DP := 640.0

var page: PanelContainer
var address: TextField
var suggest: SuggestList
var logo: TextureRect
var history_button: IconButton
var bookmarks_box: VBoxContainer
var bookmarks_flow: HFlowContainer
var recent_grid: GridContainer
var recent_empty: EmptyState
var sample_button: Button
## The open card menu (a popover or action sheet), if any.
var menu: Menu
var _column: VBoxContainer
var _margin: MarginContainer


func make_model() -> ScreenModel:
	return StartModel.new()


func build() -> void:
	show_time = -1.0
	logo = TextureRect.new()
	logo.texture = Ui.icon(&"box", 30)
	logo.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	var settings := B.named(IconButton.make(&"settings", Commands.tooltip(&"settings"), model.open_settings), "Settings")
	var head := B.hbox(&"", [logo, B.expand(Text.title("Webspace")), settings])

	address = B.named(TextField.new(), "Address")
	address.placeholder = "Type a space address"
	address.leading_icon = &"search"
	address.edit.accessibility_name = "Address"
	address.keyboard = TextField.KEYBOARD_URL
	# The arrow and Enter both open what is typed.
	address.set_action(&"chevron-right", "Open", func() -> void: _submit(address.text), true)

	bookmarks_flow = B.flow()
	bookmarks_box = B.named(B.vbox(&"", [_section_head("Bookmarks"), bookmarks_flow]), "Bookmarks")
	history_button = B.named(IconButton.make(&"history", Commands.tooltip(&"history"), model.open_history, "History"), "History")
	recent_grid = B.grid(4)
	recent_empty = EmptyState.make(&"history", "No spaces yet", "Spaces you open show up here, with a picture of where you were.")
	var recent_box := B.named(B.vbox(&"", [_section_head("Recent", history_button), recent_grid, recent_empty]), "Recent")

	sample_button = B.named(B.button("Try a sample: Plaza · built into the app, works offline", &"DashedButton",
		model.open_sample), "Sample")
	sample_button.icon = Ui.icon(&"box", 22)
	sample_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	# Wraps on narrow screens instead of holding the whole page wide.
	sample_button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sample_button.focus_mode = Control.FOCUS_ALL
	sample_button.custom_minimum_size.y = Ui.dp(SAMPLE_DP)

	_column = B.vbox(&"", [head, address, bookmarks_box, recent_box, sample_button])
	_column.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_margin = B.pad(&"Pad40", _column)
	page = B.named(B.card(B.scroll(_margin), &"Page"), "Page")
	add_child(page)
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	suggest = SuggestList.new()
	add_child(suggest)
	suggest.attach(address.edit, model.suggest)
	suggest.chosen.connect(func(a: String) -> void:
		address.edit.release_focus()
		model.open(a))
	resized.connect(_layout)
	Bind.on(self, Ui.scale_changed, _on_scale_changed)
	Bind.on(self, Ui.colors_changed, _on_colors_changed)
	Bind.on(self, model.changed, _on_changed)
	_on_colors_changed()
	_layout()


func enter(_args: Dictionary) -> void:
	refresh()


func _section_head(title: String, trailing: Control = null) -> HBoxContainer:
	var l := Text.heading(title)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return B.hbox(&"", [B.expand(l), trailing])


## Rebuilds Bookmarks and Recent from the model. Cheap: at most the
## bookmarks and 12 history entries become nodes, whatever the history size.
func refresh() -> void:
	ensure_built()
	for box: Node in [bookmarks_flow, recent_grid]:
		for c in box.get_children():
			box.remove_child(c)
			c.queue_free()
	var marks: Array = model.bookmarks()
	bookmarks_box.visible = not marks.is_empty()
	for b: Dictionary in marks:
		bookmarks_flow.add_child(_bookmark_chip(b))
	var recent: Array = model.recent()
	recent_empty.visible = recent.is_empty()
	for e: Dictionary in recent:
		recent_grid.add_child(_recent_card(e))


## Cards fade in and rise, 30 ms apart (motion spec: app start).
func appear() -> void:
	rise_in(bookmarks_flow.get_children() + recent_grid.get_children())


func focus_address() -> void:
	address.edit.grab_focus()


func _bookmark_chip(b: Dictionary) -> Card:
	var chip := B.data(Card.new()) as Card  # bookmark title and address: data
	chip.theme_type_variation = &"ChipCard"
	chip.tooltip_text = b.address
	# A round dot in the space's colour with a star (a Thumbnail with no
	# picture: one rounded draw, no stylebox).
	var dot := B.named(Thumbnail.make(b.tint, DOT_DP * 0.5), "Dot") as Thumbnail
	dot.fallback_icon = &"star"
	dot.fallback_icon_dp = 15.0
	dot.custom_minimum_size = Vector2(Ui.dp(DOT_DP), Ui.dp(DOT_DP))
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var l := Text.body(b.title)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var row := B.hbox(&"", [dot, l])
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(row)
	var target: String = b.address
	chip.pressed.connect(model.open.bind(target))
	chip.long_pressed.connect(func() -> void:
		_open_menu(chip, {bookmark = true, address = target, title = l.text, host = b.host, tint = b.tint}))
	return chip


## A recent card from a StartModel.card() row.
func _recent_card(e: Dictionary) -> Card:
	var card := B.data(Card.new()) as Card  # title, address, when: data
	card.tooltip_text = e.address
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# The picture on top of the card, in the space's colour until it
	# decodes (on a worker thread), with a pulsing placeholder meanwhile.
	var picture := B.named(Thumbnail.make(e.tint), "Picture") as Thumbnail
	picture.top_only = true
	picture.custom_minimum_size.y = Ui.dp(PICTURE_COMPACT_DP if Ui.is_compact(get_viewport()) else PICTURE_DP)
	picture.loading = e.thumbnail != ""
	model.load_thumbnail(e.thumbnail, func(tex: Texture2D) -> void:
		if is_instance_valid(picture):
			picture.loading = false
			picture.texture = tex)
	var title := Text.line(e.title)
	# The host may be cut with "…"; the time keeps its own place (review M5).
	var when := B.named(Text.caption(e.when), "When")
	var host := B.expand(Text.line(e.subtitle, &"CaptionLabel"))
	var text := B.pad(&"Pad12", B.vbox(&"Tight", [title, B.hbox(&"", [host, when])]))
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := B.vbox(&"Flush", [picture, text])
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(box)
	var target: String = e.address
	card.pressed.connect(func() -> void:
		Motion.hero_from(picture)  # the picture grows into the loading card
		model.open(target))
	card.long_pressed.connect(func() -> void:
		_open_menu(card, {bookmark = false, address = target, title = title.text, host = e.subtitle,
			picture = picture.texture, tint = e.tint}))
	return card


## The card menu: Open, then Rename and Remove for bookmarks or Remove for
## recent spaces. A popover on desktop, an action sheet on phones headed
## by the space it is about (picture, name, host).
func _open_menu(at: Control, target: Dictionary) -> void:
	var items: Array = [{id = &"open", text = "Open", icon = &"external-link"}]
	if target.bookmark:
		items.append({id = &"rename", text = "Rename", icon = &"pencil"})
		items.append({id = &"remove_bookmark", text = "Remove bookmark", icon = &"star-off", destructive = true})
	else:
		items.append({id = &"remove_history", text = "Remove from history", icon = &"trash-2", destructive = true})
	menu = Menu.make(items, target.title)
	menu.set_header(target.title, target.host, target.get("picture"), target.tint)
	menu.picked.connect(_on_menu.bind(target))
	menu.open_at(at)


func _on_menu(id: StringName, target: Dictionary) -> void:
	var a: String = target.address
	var t: String = target.title
	match id:
		&"open":
			model.open(a)
		&"rename":
			rename(a, t)
		&"remove_bookmark":
			model.remove_bookmark(a)
			Snackbar.say("Bookmark removed", "Undo", model.restore_bookmark.bind(a, t))
		&"remove_history":
			model.remove_history(a)
			Snackbar.say("Removed from history", "", Callable(), Snackbar.SHORT)


## Asks for a bookmark's new name.
func rename(target: String, current: String) -> Dialog:
	var d := Dialog.make("Rename bookmark")
	d.add_field("", current, "Name")
	d.add_action(Dialog.CANCEL, "Cancel")
	d.add_action(&"save", "Save", Dialog.Style.ACCENT)
	d.chosen.connect(func(id: StringName, text: String) -> void:
		if id == &"save":
			model.rename_bookmark(target, text))
	d.open()
	return d


func _submit(text: String) -> void:
	if text.strip_edges() == "":
		return
	address.edit.release_focus()
	suggest.close()
	model.open(text)


## One column up to COLUMN_DP wide, centred; 2 recent columns on phones and
## narrow windows, 4 otherwise.
func _layout() -> void:
	var compact := Ui.is_compact(get_viewport())
	var pad := Ui.dp(PAD_COMPACT_DP if compact else PAD_DP)
	_margin.theme_type_variation = &"Pad20" if compact else &"Pad40"
	_column.theme_type_variation = &"RoomyVBox" if compact else &"WideVBox"
	# Our own width (the screen fills its host whatever the page's minimum
	# size, so after a rotation to portrait it is already the new width).
	var width := size.x
	_column.custom_minimum_size.x = minf(maxf(width - pad * 2.0, 0.0), Ui.dp(COLUMN_DP))
	# Columns follow the width we get (a narrow desktop window or a split
	# screen is not "compact" but still has no room for 4 cards).
	recent_grid.columns = 2 if compact or width < Ui.dp(NARROW_DP) else 4


## Places changed: rebuilt now while shown, else on the next open.
func _on_changed() -> void:
	if is_open():
		refresh()


func _on_scale_changed(_s: float) -> void:
	_layout()


func _on_colors_changed() -> void:
	logo.modulate = Ui.color(&"accent")
