class_name GameBar
extends VBoxContainer
## The score bar of a round: a chip per team with its mark, name and score (yours
## outlined), the clock between them, and your own points, place and lives where
## the game has them (GameModel.bar). Where the chips don't fit `room` the names
## go first, then the clock and what isn't a team move to a row of their own,
## then the teams share two rows, so nothing is ever cut.

## Width it may take, px (HudLayout).
var room := INF:
	set(v):
		if not is_equal_approx(v, room):
			room = v
			_fit()

var _chips := {}  # id -> ScrimChip
var _rows: Array[HBoxContainer] = []
var _bar: Array[Dictionary] = []


func _init() -> void:
	name = "GameBar"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	B.spacing(self, &"xs")
	for i in 3:
		var row := B.hbox(&"xs")
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(row)
		_rows.append(row)


func _ready() -> void:
	Bind.rescaled(self, _fit)


func show_bar(bar: Array[Dictionary]) -> void:
	_bar = bar
	visible = not bar.is_empty()
	var ids := bar.map(func(c: Dictionary) -> StringName: return c.id)
	for id: StringName in _chips.keys():
		if id not in ids:
			(_chips[id] as Node).free()
			_chips.erase(id)
	for c in bar:
		var chip := _chips.get(c.id) as ScrimChip
		if chip == null:
			chip = B.named(ScrimChip.make("").as_data(), String(c.id).capitalize().replace(" ", ""))
			_chips[c.id] = chip
			_rows[0].add_child(chip)
		if chip.icon_name != c.icon:
			chip.icon_name = c.icon
		if chip.icon_colour != c.colour:
			chip.icon_colour = c.colour
		chip.marked = c.mine
		chip.tone = c.tone
		if chip.value != c.value:
			if chip.value != "" and c.id != &"clock":
				Motion.press(chip, true)  # a point: the chip nods
			chip.value = c.value
	_fit()


func _fit() -> void:
	if _bar.is_empty():
		return
	var teams := _bar.filter(_is_team).size()
	_lay(true, _bar.size(), false)
	for rows: Array in [[_bar.size(), false], [teams, true], [ceili(teams / 2.0), true]]:
		if get_combined_minimum_size().x <= room:
			return
		_lay(false, rows[0], rows[1])


## Lays the chips out: `most` teams in a row, and the others among them or in
## the last row (`apart`).
func _lay(names: bool, most: int, apart: bool) -> void:
	var at := [0, 0, 0]
	for c in _bar:
		var chip: ScrimChip = _chips[c.id]
		chip.text = c.name if names else ""
		chip.accessibility_name = c.says  # in full, whatever shows
		var row := 2 if apart and not _is_team(c) else (1 if apart and at[0] >= most else 0)
		if chip.get_parent() != _rows[row]:
			chip.get_parent().remove_child(chip)
			_rows[row].add_child(chip)
		_rows[row].move_child(chip, at[row])
		at[row] += 1
	for i in _rows.size():
		_rows[i].visible = at[i] > 0


func _is_team(c: Dictionary) -> bool:
	return String(c.id).begins_with("team")
