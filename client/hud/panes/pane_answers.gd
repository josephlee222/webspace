class_name PaneAnswers
extends RefCounted
## A pane document's choices blocks (PaneDocumentView): their answer
## grids, the pick made here before the room says, and the 1-4 keys. A
## grid inside an each block is one of many: those come and go with the
## list, so every lookup skips grids that are gone.

## An answer was picked here (the view fills again to show it).
signal picked

const COLUMN_DP := 120.0
const KEYS := [KEY_1, KEY_2, KEY_3, KEY_4]

var model: PaneModel
var interactive := false
## func(button: String, value: String) -> bool: the view's press.
var press: Callable

## Answers picked here before the room says (choices without `selected`).
var _picked := {}
var _blocks: Array[Dictionary] = []
var _grids: Array[GridContainer] = []


func _init(m: PaneModel, interactive_: bool, press_: Callable) -> void:
	model = m
	interactive = interactive_
	press = press_


func clear() -> void:
	_blocks.clear()
	_grids.clear()
	_picked.clear()


## A grid for `block`'s answers (fill() puts them in).
func grid_for(block: Dictionary) -> GridContainer:
	var grid := B.grid(int(block.number))
	grid.name = "Choices"
	_blocks.append(block)
	_grids.append(grid)
	return grid


## Puts the model's answers in `grid` (after the model entered its item,
## inside an each block). `enabled`: they can be picked.
func fill(grid: GridContainer, block: Dictionary, enabled: bool) -> void:
	var items := model.choices(block)
	var revealed := model.revealed(block)
	var key: String = block.name
	if grid.get_child_count() != items.size():
		for c in grid.get_children():
			c.free()
		for i in items.size():
			var b := ChoiceButton.make(i, "")
			B.expand(b)
			b.custom_minimum_size.x = Ui.dp(COLUMN_DP)
			b.clickable = interactive
			b.chosen.connect(choose.bind(grid, block))
			grid.add_child(b)
	# Until the room says what was picked, the pick made here shows.
	var said := items.any(func(it: Dictionary) -> bool: return it.state != ChoiceButton.State.NORMAL)
	var open := interactive and not revealed and enabled
	grid.set_meta(&"open", open)
	for i in items.size():
		var b := grid.get_child(i) as ChoiceButton
		var item: Dictionary = items[i]
		b.label.text = item.text
		b.set_meta(&"value", item.value)
		var st: ChoiceButton.State = item.state
		if not said and _picked.get(key) == item.value:
			st = ChoiceButton.State.CHOSEN
		b.state = st
		b.clickable = open
		b.key_hint = open and InputMode.current != InputMode.Kind.TOUCH


## Answer `i` of `grid` picked. True when the room heard it.
func choose(i: int, grid: GridContainer, block: Dictionary) -> bool:
	if not is_instance_valid(grid) or i >= grid.get_child_count() or not grid.get_meta(&"open", true):
		return false
	var value: String = grid.get_child(i).get_meta(&"value", "")
	if not press.call(String(block.name), value):
		return false
	_picked[String(block.name)] = value
	picked.emit()
	return true


## The first answers that can still be picked, or null.
func open_grid() -> GridContainer:
	_prune()
	for grid in _grids:
		if grid.get_meta(&"open", true) and (not grid.is_inside_tree() or grid.is_visible_in_tree()):
			return grid
	return null


## A 1-4 key: picks that answer of the first open question. True when it did.
func key(keycode: int) -> bool:
	var i := KEYS.find(keycode)
	var grid := open_grid()
	if i < 0 or grid == null or i >= grid.get_child_count():
		return false
	return choose(i, grid, _blocks[_grids.find(grid)])


## Drops grids an each block took away.
func _prune() -> void:
	for at in range(_grids.size() - 1, -1, -1):
		if not is_instance_valid(_grids[at]) or _grids[at].is_queued_for_deletion():
			_grids.remove_at(at)
			_blocks.remove_at(at)
