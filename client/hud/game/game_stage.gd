class_name GameStage
extends Control
## The middle of the screen in a game: the last seconds before a round as one
## big number, and the result with who won and the standings (GameModel.count
## and result). Only to look at: it takes no taps and goes by itself.

## The result's width, dp (less where the screen has less).
const RESULT_DP := 260.0
const ICON_DP := 28.0
const MARK_DP := 16.0
const PLACE_DP := 24.0

var number: Label
var number_box: WorldPanel
var result_box: WorldPanel
var icon: TextureRect
var title: Label
var note: Label
var rows: VBoxContainer
var column: VBoxContainer
## Width it may take, px (HudLayout).
var room := INF:
	set(v):
		if not is_equal_approx(v, room):
			room = v
			_fit()
var _result := {}


func _init() -> void:
	name = "GameStage"
	visible = false
	number = B.data(Text.make("", &"display"))
	number_box = WorldPanel.around(B.pad(&"sm", B.align(number)))
	number_box.name = "Count"
	icon = TextureRect.new()
	icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	title = B.data(Text.make("", &"title"))
	note = B.data(Text.make("", &"small"))
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rows = B.vbox(&"xs")
	var head := B.hbox(&"sm", [icon, title])
	head.alignment = BoxContainer.ALIGNMENT_CENTER
	column = B.vbox(&"sm", [head, note, rows])
	result_box = WorldPanel.around(B.pad(&"sm", column))
	result_box.name = "Result"
	for box: WorldPanel in [number_box, result_box]:
		box.tall = true
		box.visible = false
		add_child(box)
	_let_through(self)


func _ready() -> void:
	Bind.rescaled(self, _fit)


func show_state(m: GameModel) -> void:
	if m.count > 0 and number.text != str(m.count):
		number.text = str(m.count)
		number_box.accessibility_name = number.text
		if number_box.visible:
			Motion.press(number_box, true)
	_swap(number_box, m.count > 0)
	if not m.result.is_empty() and m.result != _result:
		_result = m.result
		_show_result()
	_swap(result_box, not m.result.is_empty())
	visible = number_box.visible or result_box.visible
	update_minimum_size()  # the slot places it again


## The size of what shows, for the slot.
func _get_minimum_size() -> Vector2:
	var out := Vector2.ZERO
	for box: WorldPanel in [number_box, result_box]:
		if box.visible:
			out = out.max(box.get_combined_minimum_size())
	return out


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		for box: WorldPanel in [number_box, result_box]:
			box.size = box.get_combined_minimum_size()
			box.position = ((size - box.size) * 0.5).round()
			box.pivot_offset = box.size * 0.5


func _swap(box: WorldPanel, on: bool) -> void:
	if on and not box.visible:
		Motion.show(box, Motion.Kind.POP)
	elif not on and box.visible:
		box.visible = false  # what comes next takes its place


func _show_result() -> void:
	B.icon(icon, _result.icon, ICON_DP)
	icon.modulate = _result.colour
	title.text = _result.title
	note.text = _result.note
	note.visible = _result.note != ""
	result_box.accessibility_name = _result.title
	for r in rows.get_children():
		r.free()
	for r: Dictionary in _result.rows:
		rows.add_child(_row(r))
	rows.visible = rows.get_child_count() > 0
	_let_through(rows)
	_fit()


## The title and the note wrap to the width there is.
func _fit() -> void:
	column.custom_minimum_size.x = 0.0
	var pad := result_box.get_combined_minimum_size().x - column.get_combined_minimum_size().x
	var width := minf(Ui.dp(RESULT_DP), room - pad)
	var beside := icon.get_combined_minimum_size().x + icon.get_parent_control().get_theme_constant(&"separation")
	Text.wrap_to(title, width - beside)
	Text.wrap_to(note, width)
	column.custom_minimum_size.x = width
	update_minimum_size()


## "1  ● Blue  41", yours in the accent colour.
func _row(r: Dictionary) -> Control:
	var tone := &"accent" if r.mine else &"neutral"
	var place: Label = B.data(Text.make(str(r.place), &"heading", tone))
	B.width(place, PLACE_DP)
	var who: Label = B.data(Text.line(r.name, &"body", tone))
	var parts: Array = [place, B.expand(who), B.data(Text.make(r.value, &"heading", tone))]
	if r.icon != &"":
		var mark := TextureRect.new()
		mark.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		B.icon(mark, r.icon, MARK_DP)
		mark.modulate = r.colour
		parts.insert(1, mark)
	return B.hbox(&"sm", parts)


func _let_through(c: Control) -> void:
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in c.get_children():
		if child is Control:
			_let_through(child)
