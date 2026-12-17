class_name AddressSuggest
extends PanelContainer
## Suggestions under an address field (plan M6.10, M6.13): bookmarks and
## history matching what is typed, from Places.suggest. Up/Down pick a row,
## Enter or a tap opens it. Attach to a LineEdit (a TextField's `edit`); it
## places itself under it. Rows are kit ListRows (U2): title, address and a
## star or clock.

## A suggestion was chosen.
signal chosen(address: String)

const ROWS := 6

var field: LineEdit
var list: VBoxContainer
var _rows: Array[ListRow] = []
var _addresses := PackedStringArray()
var _index := -1


func _init() -> void:
	theme_type_variation = &"Sheet"
	visible = false
	top_level = true  # floats above the layout it is declared in
	list = VBoxContainer.new()
	list.theme_type_variation = &"TightVBox"
	add_child(list)


## Hooks `edit`. The panel is shown under it while it has focus and text.
func attach(edit: LineEdit) -> void:
	field = edit
	edit.text_changed.connect(func(_t: String) -> void: refresh())
	edit.focus_entered.connect(refresh)
	edit.focus_exited.connect(func() -> void:
		# A tap on a row takes focus first; let its press land.
		if not is_inside_tree():
			return
		await get_tree().create_timer(0.15).timeout
		if is_inside_tree():
			close())
	edit.gui_input.connect(_on_field_input)
	# The field can still be settling (a sheet sliding in, a rotation).
	edit.resized.connect(func() -> void:
		if visible:
			_place())


func refresh() -> void:
	# Nothing typed: the page already shows bookmarks and recent places.
	if field == null or not field.has_focus() or field.text.strip_edges() == "":
		close()
		return
	var found := Places.suggest(field.text.strip_edges(), ROWS)
	for r in _rows:
		list.remove_child(r)
		r.queue_free()
	_rows.clear()
	_addresses.clear()
	_index = -1
	for s: Dictionary in found:
		var r := ListRow.make(s.title if s.title != "" else s.address, s.address if s.title != "" else "",
			&"star" if s.bookmark else &"history")
		r.tooltip_text = s.address
		r.focus_mode = Control.FOCUS_NONE  # typing stays in the field
		var address: String = s.address
		r.pressed.connect(func() -> void: _choose(address))
		list.add_child(r)
		_rows.append(r)
		_addresses.append(address)
	if _rows.is_empty():
		close()
		return
	_place()
	if not visible:
		Motion.show(self, Motion.Kind.POP)


func close() -> void:
	_index = -1
	if visible:
		Motion.hide(self, Motion.Kind.POP)


func is_open() -> bool:
	return visible and not _rows.is_empty()


func _place() -> void:
	var r := field.get_global_rect()
	global_position = Vector2(r.position.x, r.end.y + Ui.dp(6))
	size = Vector2(r.size.x, 0)
	custom_minimum_size.x = r.size.x
	reset_size()


func _on_field_input(event: InputEvent) -> void:
	if not is_open():
		return
	if event.is_action_pressed(&"ui_down"):
		_highlight(mini(_index + 1, _rows.size() - 1))
	elif event.is_action_pressed(&"ui_up"):
		_highlight(maxi(_index - 1, -1))
	elif event.is_action_pressed(&"ui_cancel"):
		close()
	elif _index >= 0 and (event.is_action_pressed(&"ui_text_submit") or event.is_action_pressed(&"ui_accept")):
		_choose(_addresses[_index])
	else:
		return
	field.accept_event()


func _highlight(i: int) -> void:
	_index = i
	for j in _rows.size():
		_rows[j].theme_type_variation = &"ListRowHover" if j == i else &"ListRow"


func _choose(address: String) -> void:
	close()
	chosen.emit(address)
