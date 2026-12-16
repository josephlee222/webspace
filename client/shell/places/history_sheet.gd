class_name HistorySheet
extends Sheet
## History (plan M6.1): search, open, delete one, clear all. A side panel on
## desktop, a bottom sheet on phones (Sheet).

signal open_requested(address: String)

const LIMIT := 200

var search: TextField
var rows: VBoxContainer
var empty: EmptyState
var clear_button: Button
## The last confirm or row menu opened (tests).
var dialog: Dialog
var menu: Menu


func _init() -> void:
	super()
	name = "History"
	title = "History"
	sheet_fraction = 0.85
	search = TextField.new()
	search.placeholder = "Search history"
	search.leading_icon = &"search"
	search.text_changed.connect(func(_t: String) -> void: refresh())
	content.add_child(search)
	var scroll := ScrollContainer.new()
	scroll.follow_focus = true
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	content.add_child(scroll)
	rows = VBoxContainer.new()
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.theme_type_variation = &"TightVBox"
	scroll.add_child(rows)
	empty = EmptyState.make(&"history", "No history yet", "Spaces you visit are listed here.")
	content.add_child(empty)
	clear_button = Button.new()
	clear_button.text = "Clear all history"
	clear_button.icon = Ui.icon(&"trash-2", 18)
	clear_button.focus_mode = Control.FOCUS_ALL
	clear_button.pressed.connect(confirm_clear)
	content.add_child(clear_button)


func _ready() -> void:
	super()
	Places.changed.connect(func() -> void:
		if visible:
			refresh())


func open() -> void:
	search.text = ""
	refresh()
	super()


func refresh() -> void:
	for c in rows.get_children():
		rows.remove_child(c)
		c.queue_free()
	var q := search.text.strip_edges()
	var found := Places.search_history(q, LIMIT) if q != "" else Places.history(LIMIT)
	empty.visible = found.is_empty()
	if q == "":
		empty.set_content(&"history", "No history yet", "Spaces you visit are listed here.")
	else:
		empty.set_content(&"search-x", "Nothing found", "Nothing matches “%s”." % q)
	clear_button.disabled = Places.history(1).is_empty()
	for e: Dictionary in found:
		rows.add_child(_row(e))


## Asks before clearing everything; there is no undo.
func confirm_clear() -> Dialog:
	dialog = Dialog.confirm("Clear all history?", "Recent spaces and their pictures are removed from this device.",
		"Clear", Dialog.Style.DANGER)
	dialog.chosen.connect(func(id: StringName, _t: String) -> void:
		if id == &"ok":
			Places.clear_history())
	dialog.open()
	return dialog


func _row(e: Dictionary) -> ListRow:
	var t: String = e.title if e.title != "" else Places.host_of(e.address)
	var row := ListRow.make(t, "%s · %s" % [Places.host_of(e.address), Places.when(e.last_visit)], &"history")
	row.tooltip_text = e.address
	var address: String = e.address
	row.pressed.connect(_open.bind(address))
	row.long_pressed.connect(func() -> void:
		menu = Menu.make([
			{id = &"open", text = "Open", icon = &"external-link"},
			{id = &"remove", text = "Remove from history", icon = &"trash-2", destructive = true},
		], t)
		menu.picked.connect(func(id: StringName) -> void:
			if id == &"open":
				_open(address)
			else:
				Places.remove_history(address))
		menu.open_at(row))
	var remove := IconButton.make(&"x", "Remove from history", func() -> void: Places.remove_history(address))
	remove.name = "Remove"
	row.add_trailing(remove)
	row.add_swipe_action(&"trash-2", "Remove from history", func() -> void: Places.remove_history(address), true)
	return row


func _open(address: String) -> void:
	close()
	open_requested.emit(address)
