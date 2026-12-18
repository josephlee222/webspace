class_name HistoryScreen
extends Screen
## History (plan M6.1; a Screen since S1): search, open, delete one, clear
## all. A bottom sheet on portrait phones, a left panel on landscape phones
## so the world stays in view (v0.2 M7.19, review M11), a side panel
## elsewhere (the kit's Sheet, which registers itself with UiStack). Rows
## come from HistoryModel, grouped Today, Yesterday, Earlier, each with the
## space's picture, and are built a page at a time by ListView.

## Row pictures, dp square.
const THUMB_DP := 40.0
## The side panel's width on larger screens, dp.
const SIDE_DP := 380.0

var sheet: Sheet
var search: TextField
var list: ListView
var empty: EmptyState
var clear_button: Button
## The last confirm or row menu opened (tests).
var dialog: Dialog
var menu: Menu

var _from_sheet := false  # the sheet closed itself (Esc, its ×, Back)


func make_model() -> ScreenModel:
	return HistoryModel.new()


func build() -> void:
	sheet = B.named(Sheet.new(), "History")
	sheet.title = "History"
	sheet.sheet_fraction = 0.85
	sheet.closed.connect(_on_sheet_closed)
	sheet.visibility_changed.connect(func() -> void:
		if not sheet.visible and not is_open():
			hide())
	add_child(sheet)
	search = TextField.new()
	search.placeholder = "Search history"
	search.leading_icon = &"search"
	search.text_changed.connect(func(t: String) -> void: model.query = t)
	list = ListView.new()
	list.key = &"address"
	list.row_builder = _row
	list.section_of = func(item: Dictionary) -> String: return item.day
	empty = EmptyState.make(&"history", "No history yet", "Spaces you visit are listed here.")
	empty.size_flags_vertical = Control.SIZE_EXPAND_FILL  # centred in the sheet, not under an empty list
	clear_button = IconButton.make(&"trash-2", "Clear all history", confirm_clear, "Clear all history")
	clear_button.name = "ClearAll"
	clear_button.style = &"FlatDangerButton"
	# As wide as its icon and label, centred: a stretched Button puts the
	# icon at the far edge, away from its words (review D10).
	clear_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	B.add(sheet.content, [search, list, empty, clear_button])
	Bind.on(self, model.changed, refresh)


func enter(_args: Dictionary) -> void:
	search.text = ""
	model.query = ""
	refresh()
	Motion.stagger(list.rows.get_children(), Motion.Kind.NUDGE)


func present() -> void:
	show()
	var window := get_viewport_rect().size
	var left := Ui.is_compact(get_viewport()) and window.x > window.y
	sheet.edge = Sheet.Edge.LEFT if left else Sheet.Edge.AUTO
	sheet.side_width = UiTokens.SIDE_SHEET if left else SIDE_DP
	# Over a page (the start page, a sheet on a phone) the rest dims; the
	# left panel in a space keeps the world in view.
	sheet.use_scrim = not left
	sheet.open()


func conceal() -> void:
	if not _from_sheet:
		sheet.close()


## Shows the model's rows (only while open: closed, changes wait for the
## next open).
func refresh() -> void:
	if not _built or not is_open():
		return
	var found: Array = model.items()
	list.set_items(found)
	list.visible = not found.is_empty()
	empty.visible = found.is_empty()
	if model.query == "":
		empty.set_content(&"history", "No history yet", "Spaces you visit are listed here.")
	else:
		empty.set_content(&"search-x", "Nothing found", tr("Nothing matches “%s”.") % model.query)
	clear_button.disabled = not model.has_any()


## Asks before clearing everything; there is no undo.
func confirm_clear() -> Dialog:
	dialog = Dialog.confirm("Clear all history?", "Recent spaces and their pictures are removed from this device.",
		"Clear", Dialog.Style.DANGER)
	dialog.chosen.connect(func(id: StringName, _t: String) -> void:
		if id == &"ok":
			model.clear())
	dialog.open()
	return dialog


func _row(item: Dictionary) -> ListRow:
	var row := B.data(ListRow.make(item.title, item.subtitle)) as ListRow  # a visited space: data
	var thumb := row.set_picture(null, item.thumb_path, model.load_thumb, &"box", THUMB_DP)
	var address: String = item.address
	row.tooltip_text = address
	row.pressed.connect(_open.bind(address))
	row.long_pressed.connect(func() -> void:
		menu = Menu.make([
			{id = &"open", text = "Open", icon = &"external-link"},
			{id = &"remove", text = "Remove from history", icon = &"trash-2", destructive = true},
		], item.title)
		menu.set_header(item.title, item.host, thumb.texture)
		menu.picked.connect(func(id: StringName) -> void:
			if id == &"open":
				_open(address)
			else:
				model.remove(address))
		menu.open_at(row))
	var remove := IconButton.make(&"x", "Remove from history", model.remove.bind(address))
	remove.name = "Remove"
	row.add_trailing(remove)
	row.add_swipe_action(&"trash-2", "Remove from history", model.remove.bind(address), true)
	return row


func _open(address: String) -> void:
	close()
	model.open(address)


func _on_sheet_closed() -> void:
	_from_sheet = true
	close()
	_from_sheet = false
