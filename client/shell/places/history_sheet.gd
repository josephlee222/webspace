class_name HistorySheet
extends Sheet
## History (plan M6.1): search, open, delete one, clear all. A side panel on
## desktop, a bottom sheet on phones (Sheet).

signal open_requested(address: String)

const LIMIT := 200

var search: LineEdit
var rows: VBoxContainer
var empty_label: Label
var clear_button: Button


func _init() -> void:
	super()
	name = "History"
	title = "History"
	sheet_fraction = 0.85
	search = LineEdit.new()
	search.placeholder_text = "Search history"
	search.clear_button_enabled = true
	search.text_changed.connect(func(_t: String) -> void: refresh())
	content.add_child(search)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	content.add_child(scroll)
	rows = VBoxContainer.new()
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.add_theme_constant_override("separation", 2)
	scroll.add_child(rows)
	empty_label = Label.new()
	empty_label.theme_type_variation = &"MutedLabel"
	empty_label.text = "No history yet."
	content.add_child(empty_label)
	clear_button = Button.new()
	clear_button.text = "Clear all history"
	clear_button.icon = Ui.icon(&"trash-2", 18)
	clear_button.focus_mode = Control.FOCUS_NONE
	clear_button.pressed.connect(Places.clear_history)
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
	empty_label.visible = found.is_empty()
	empty_label.text = "No history yet." if q == "" else "Nothing matches “%s”." % q
	clear_button.disabled = Places.history(1).is_empty()
	for e: Dictionary in found:
		rows.add_child(_row(e))


func _row(e: Dictionary) -> HBoxContainer:
	var row := HBoxContainer.new()
	var open_button := Button.new()
	open_button.theme_type_variation = &"FlatButton"
	open_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	open_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	open_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	open_button.clip_text = true
	open_button.focus_mode = Control.FOCUS_NONE
	open_button.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	var t: String = e.title if e.title != "" else Places.host_of(e.address)
	open_button.text = "%s  ·  %s  ·  %s" % [t, Places.host_of(e.address), Places.when(e.last_visit)]
	open_button.tooltip_text = e.address
	var address: String = e.address
	open_button.pressed.connect(func() -> void:
		close()
		open_requested.emit(address))
	row.add_child(open_button)
	row.add_child(IconButton.make(&"x", "Remove from history", func() -> void: Places.remove_history(address)))
	return row
