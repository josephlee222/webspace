class_name StartScreen
extends Screen
## The page shown at launch and from Home (plan M6.10; a Screen since S3):
## an address field, Continue, its server's spaces (ServerSpacesRow, R.29),
## Bookmarks, Recent (the last 12) and the offline sample. Also the new-tab
## page. On first launch a WelcomeCard asks for a name and an avatar.
##
## It only asks to open things (StartModel's signals); main opens them and
## turns the 3D world off meanwhile. Route "start" sits in the HUD layer and
## is not closable: Back from here leaves the app.

## Bookmark dot, recent card pictures and the sample button, dp.
const DOT_DP := 32.0
const PICTURE_DP := 104.0
const PICTURE_COMPACT_DP := 94.0
const SAMPLE_DP := 56.0
## The Continue card's picture (16:9), dp: wide screens, phones.
const CONTINUE_DP := Vector2(300.0, 168.0)
const CONTINUE_COMPACT_DP := Vector2(112.0, 72.0)
## Recent: 2 columns under NARROW_DP, 5 from WIDE_DP, else 4 (column dp).
const NARROW_DP := 640.0
const WIDE_DP := 880.0
## Narrower (dp), the Continue card stacks: picture, words, full-width Open.
const CONTINUE_STACK_DP := 380.0

var page: PanelContainer
var address: TextField
var suggest: SuggestList
var logo: TextureRect
var history_button: IconButton
var bookmarks_box: VBoxContainer
var bookmarks_flow: HFlowContainer
var recent_grid: GridContainer
var recent_empty: EmptyState
## The last space, big, with Open (D1): hidden with no history.
var continue_card: Card
var continue_picture: Thumbnail
var continue_title: Label
var continue_where: Label
var continue_caption: Label
var continue_open: Button
var _continue_row: BoxContainer
var _continue_address := ""
var sample_button: Button
var server_row: ServerSpacesRow
## First launch: a name and an avatar (v0.3 M15.14).
var welcome: WelcomeCard
## The open card menu (a popover or action sheet), if any.
var menu: Menu
var _column: VBoxContainer
var _inset: Inset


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
	address.placeholder_short = "Go to address"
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

	sample_button = B.named(B.data(B.button(tr("Try a sample: %s · built into the app, works offline")
		% model.sample_title(), &"DashedButton", model.open_sample)), "Sample")
	sample_button.icon = Ui.icon(&"box", 22)
	sample_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	# Wraps on narrow screens instead of holding the whole page wide.
	sample_button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sample_button.focus_mode = Control.FOCUS_ALL
	sample_button.custom_minimum_size.y = Ui.dp(SAMPLE_DP)

	_build_continue()
	welcome = WelcomeCard.new(model)
	server_row = ServerSpacesRow.new(model.open, model.open_spaces)
	_column = B.vbox(&"", [head, welcome, address, continue_card, server_row, bookmarks_box, recent_box, sample_button])
	# One centred column, as wide as a page gets (D1), padded top and bottom.
	_inset = B.inset(B.column(_column, &"page"), [&"p40", &"none"])
	page = B.named(B.card(B.scroll(_inset), &"Page"), "Page")
	add_child(page)
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	suggest = SuggestList.new()
	add_child(suggest)
	suggest.attach(address.edit, model.suggest)
	suggest.chosen.connect(func(a: String) -> void:
		address.edit.release_focus()
		model.open(a))
	resized.connect(_layout)
	Bind.on(self, Ui.scale_changed, func(_s: float) -> void: _layout())
	Bind.on(self, Ui.colors_changed, _on_colors_changed)
	Bind.on(self, model.changed, _on_changed)
	_on_colors_changed()
	_layout()


func enter(_args: Dictionary) -> void:
	refresh()


## The Continue card: the last space's picture, name, where, and Open.
func _build_continue() -> void:
	continue_picture = B.named(Thumbnail.new(), "Picture") as Thumbnail
	continue_caption = Text.caption("Continue where you left off")
	continue_title = B.named(Text.title(""), "Title")
	continue_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED  # a space's name
	continue_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	continue_where = B.named(Text.line("", &"CaptionLabel"), "Where")
	continue_where.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	continue_where.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var open := B.named(B.button("Open", &"AccentButton", func() -> void: _continue()), "Open") as Button
	open.focus_mode = Control.FOCUS_ALL
	continue_open = open
	var words := B.expand(B.vbox(&"Tight", [continue_caption, continue_title, continue_where]))
	words.alignment = BoxContainer.ALIGNMENT_CENTER
	open.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_continue_row = BoxContainer.new()  # a column when narrow (_layout); HBoxContainer can't turn
	_continue_row.theme_type_variation = &"LooseHBox"
	B.add(_continue_row, [continue_picture, words, open])
	_continue_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# The tooltip is the address (data); its caption and button translate.
	continue_card = B.named(B.data(B.add(Card.new(), [B.inset(_continue_row, &"md")])), "Continue") as Card
	for ours: Control in [continue_caption, open]:
		ours.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_ALWAYS
	continue_card.pressed.connect(_continue)
	continue_card.resized.connect(_fit_continue_picture)
	for c: Control in [words, continue_picture]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE


## Stacked, the Continue picture spans the card at 16:9.
func _fit_continue_picture() -> void:
	if _continue_row.vertical:
		var w := continue_card.size.x - Ui.dp(UiTokens.SPACE_MD * 2.0)
		continue_picture.custom_minimum_size = Vector2(0.0, roundf(maxf(w, 0.0) * 9.0 / 16.0))


func _continue() -> void:
	if _continue_address != "":
		Motion.hero_from(continue_picture)
		model.open(_continue_address)


func _section_head(title: String, trailing: Control = null) -> HBoxContainer:
	var l := Text.heading(title)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return B.hbox(&"", [B.expand(l), trailing])


## Rebuilds Bookmarks and Recent from the model. Cheap: at most the
## bookmarks and 12 history entries become nodes, whatever the history size.
func refresh() -> void:
	ensure_built()
	welcome.render()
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
	_fill_continue(recent[0] if not recent.is_empty() else {})
	server_row.show_for(model.server_origin(), recent_grid.columns, Ui.is_compact(get_viewport()))


func _fill_continue(e: Dictionary) -> void:
	continue_card.visible = not e.is_empty()
	_continue_address = e.get("address", "")
	if e.is_empty():
		return
	continue_title.text = e.title
	continue_where.text = "%s · %s" % [e.subtitle, e.when]
	continue_card.tooltip_text = e.address
	continue_picture.tint = e.tint
	continue_picture.initial = e.title
	continue_picture.texture = null
	continue_picture.loading = e.thumbnail != ""
	model.load_thumbnail(e.thumbnail, continue_picture.loaded)


## Cards fade in and rise, 30 ms apart (motion spec: app start).
func appear() -> void:
	rise_in([continue_card] + bookmarks_flow.get_children() + recent_grid.get_children())


func focus_address() -> void:
	address.edit.grab_focus()


func _bookmark_chip(b: Dictionary) -> Card:
	var chip := B.data(Card.new()) as Card  # bookmark title and address: data
	chip.theme_type_variation = &"ChipCard"
	chip.tooltip_text = b.address
	# A round dot in the space's colour with a star (one rounded draw).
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
	picture.initial = e.title  # a cover until (or unless) a picture arrives
	picture.custom_minimum_size.y = Ui.dp(PICTURE_COMPACT_DP if Ui.is_compact(get_viewport()) else PICTURE_DP)
	picture.loading = e.thumbnail != ""
	model.load_thumbnail(e.thumbnail, picture.loaded)  # a method: dropped once the card is freed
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


## One centred column at most a page wide (ContentColumn); Recent's
## columns and the Continue card's layout follow its width.
func _layout() -> void:
	var compact := Ui.is_compact(get_viewport())
	_inset.set_sides([&"xl", &"none"] if compact else [&"p40", &"none"])
	_column.theme_type_variation = &"RoomyVBox" if compact else &"WideVBox"
	# Columns follow the column's width (a narrow window has no room for 4).
	var column := minf(size.x, Ui.dp(UiTokens.COLUMNS.page))
	if compact or column < Ui.dp(NARROW_DP):
		recent_grid.columns = 2
	else:
		recent_grid.columns = 5 if column >= Ui.dp(WIDE_DP) else 4
	var small := compact or column < Ui.dp(NARROW_DP)
	var stacked := column < Ui.dp(CONTINUE_STACK_DP)
	_continue_row.vertical = stacked
	continue_picture.custom_minimum_size = Ui.dp_size(CONTINUE_COMPACT_DP if small else CONTINUE_DP)
	_fit_continue_picture()
	continue_picture.size_flags_horizontal = Control.SIZE_FILL if stacked else Control.SIZE_SHRINK_BEGIN
	continue_open.size_flags_horizontal = Control.SIZE_FILL if stacked else Control.SIZE_SHRINK_END
	continue_caption.text = "Continue" if small else "Continue where you left off"


## Places changed: rebuilt now while shown, else on the next open.
func _on_changed() -> void:
	if is_open():
		refresh()


func _on_colors_changed() -> void:
	logo.modulate = Ui.color(&"accent")
