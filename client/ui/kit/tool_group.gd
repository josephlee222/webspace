class_name ToolGroup
extends BoxContainer
## A row or column of tools: the editor's rail and tool bar, the Build Yard's
## tools. Sections, split by a thin rule:
##
## - PICK_ONE: one of them is in use (the shapes, Place/Erase/Pick).
## - TOGGLES: each on or off by itself (Mirror, Layers).
## - ACTIONS: plain buttons.
##
## The tool in use is an IconButton `selected` (the accent, and a pressed
## state for screen readers). The owner decides what is in use: a press
## only asks, through picked(id), toggled(id, on) or pressed(id), and the
## owner answers with pick(id) and set_on(id, on).
##
## One tab stop for the whole group (the tool in use, else the first);
## the arrow keys and a gamepad's D-pad move along it, Home and End to
## the ends, and on out past them. A pick-one section with a fold title folds into one button
## that opens a Menu while `folded` (phones).
##
##     var g := ToolGroup.make(true, ToolGroup.Labels.UNDER)
##     g.add_section(&"tools", ToolGroup.Kind.PICK_ONE, [
##         {id = &"place", icon = &"box", text = "Place"},
##         {id = &"erase", icon = &"eraser", text = "Erase"}])
##     g.add_section(&"mirror", ToolGroup.Kind.TOGGLES, [
##         {id = &"mirror", icon = &"flip-horizontal-2", text = "Mirror"}])
##     g.picked.connect(func(id: StringName) -> void: model.set_tool(id))

## A pick-one tool was pressed (or chosen from a folded section's Menu).
signal picked(id: StringName)
## A toggle was pressed: `on` is what it asks for.
signal toggled(id: StringName, on: bool)
## An action was pressed.
signal pressed(id: StringName)

enum Labels { UNDER, BESIDE, NONE }
enum Kind { PICK_ONE, TOGGLES, ACTIONS }

## Sizes, dp.
const SIZE_DP := 48.0
const ICON_DP := 20.0

## Names under the icons, beside them, or none (the name stays the
## button's accessible name and tooltip).
var labels := Labels.UNDER:
	set(value):
		labels = value
		_relabel()
## Each button's side in dp.
var size_dp := SIZE_DP:
	set(value):
		size_dp = value
		for b: IconButton in _buttons.values() + _folds():
			b.size_dp = value
## Buttons across a column (2: two columns side by side). Rows run in one line.
var across := 1:
	set(value):
		across = maxi(1, value)
		_regrid()
## Pick-one sections with a fold title show as one button and a Menu.
var folded := false:
	set(value):
		folded = value
		_refold()
## The tools' look while not in use (B.button's looks): plain in a bar or
## rail, filled over the world. Set before add_section.
var look := &"plain"
## The menu a folded section opened (null when none is open).
var menu: Menu

var _sections: Array[Dictionary] = []
var _buttons := {}  # id -> IconButton
var _items := {}  # id -> {text, icon, section}
var _on := {}  # id -> true for the tools in use and toggles on
var _shown := {}  # id -> false for tools the owner hid
var _stop: IconButton  # the group's one tab stop


## A group of tools down (`vertical`) or along.
static func make(vertical_ := false, labels_ := Labels.UNDER, look_ := &"plain") -> ToolGroup:
	var g := ToolGroup.new()
	g.vertical = vertical_
	g.labels = labels_
	g.look = look_
	return g


func _init() -> void:
	name = "Tools"
	B.spacing(self, &"xs")


## Adds a section. `items`: {id, icon, text, tip?, icon_only?}; `text` is
## English (tr() on the way in), `tip` an already translated tooltip with
## its shortcut. An `icon_only` tool never shows its name (the owner may
## set a short text of its own, such as Mirror's axis).
## A pick-one section with a `fold_title` folds into a Menu of that title.
func add_section(section: StringName, kind: Kind, items: Array, fold_title := "") -> void:
	var grid := B.spacing(GridContainer.new(), &"xs") as GridContainer
	grid.name = String(section).capitalize().replace(" ", "")
	var entry := {name = section, kind = kind, grid = grid, ids = [] as Array[StringName], fold = null,
		fold_title = fold_title, rule = null}
	if not _sections.is_empty():
		entry.rule = _rule()
		add_child(entry.rule)
	add_child(grid)
	for it: Dictionary in items:
		var id: StringName = it.id
		var text := tr(it.text)
		var b := IconButton.make(it.icon, it.get("tip", text), _press.bind(id))
		b.name = it.text
		b.accessibility_name = text
		b.set_look(look)
		b.size_dp = size_dp
		b.icon_size = ICON_DP
		b.focus_entered.connect(_set_stop.bind(b))
		b.gui_input.connect(_key.bind(b))
		_buttons[id] = b
		_items[id] = {text = it.text, icon = it.icon, section = _sections.size(), icon_only = it.get("icon_only", false)}
		entry.ids.append(id)
		grid.add_child(b)
	if kind == Kind.PICK_ONE and fold_title != "":
		var f := IconButton.make(items[0].icon, tr(fold_title), _open_fold.bind(_sections.size()), tr(items[0].text))
		f.name = String(section).capitalize().replace(" ", "") + "Menu"
		f.set_look(look)
		f.size_dp = size_dp
		f.icon_size = ICON_DP
		f.focus_entered.connect(_set_stop.bind(f))
		f.gui_input.connect(_key.bind(f))
		entry.fold = f
		grid.add_child(f)
	_sections.append(entry)
	_relabel()
	_refold()


## Turns the group into a column (`down`) or a row, its rules with it.
func turn(down: bool) -> void:
	vertical = down
	_refold()


## The button of tool `id`.
func button(id: StringName) -> IconButton:
	return _buttons.get(id)


## The fold button of section `section` (null without a fold title).
func fold_button(section: StringName) -> IconButton:
	for s: Dictionary in _sections:
		if s.name == section:
			return s.fold
	return null


## Shows `id` as the one in use in its section (&"" in a section's
## place: none, e.g. while the eraser is on). No signal.
func pick(id: StringName, section := &"") -> void:
	var at: int = _items[id].section if id != &"" else _section_index(section)
	for other: StringName in _sections[at].ids:
		_set_selected(other, other == id)
	_refold()


## Shows toggle `id` on or off. No signal.
func set_on(id: StringName, on: bool) -> void:
	_set_selected(id, on)


func is_on(id: StringName) -> bool:
	return _on.get(id, false)


## Shows or hides one tool.
func show_tool(id: StringName, shown: bool) -> void:
	_shown[id] = shown
	_refold()


## Shows or hides a whole section (and its rule).
func show_section(section: StringName, shown: bool) -> void:
	for id: StringName in _sections[_section_index(section)].ids:
		_shown[id] = shown
	_refold()


## Every button a person can reach now, in reading order.
func reachable() -> Array[IconButton]:
	var out: Array[IconButton] = []
	for s: Dictionary in _sections:
		for c in (s.grid as GridContainer).get_children():
			var b := c as IconButton
			if b.visible and not b.disabled:
				out.append(b)
	return out


func _section_index(section: StringName) -> int:
	for i in _sections.size():
		if _sections[i].name == section:
			return i
	push_error("ToolGroup: no section %s" % section)
	return 0


func _set_selected(id: StringName, on: bool) -> void:
	_on[id] = on
	(_buttons[id] as IconButton).selected = on
	_restop()


func _press(id: StringName) -> void:
	match _sections[_items[id].section].kind:
		Kind.PICK_ONE:
			picked.emit(id)
		Kind.TOGGLES:
			toggled.emit(id, not is_on(id))
		_:
			pressed.emit(id)


func _folds() -> Array:
	var out := []
	for s: Dictionary in _sections:
		if s.fold:
			out.append(s.fold)
	return out


## Shows each section as its tools or its fold button, and a rule only
## between sections that show something.
func _refold() -> void:
	var any_before := false
	for s: Dictionary in _sections:
		var any := false
		var fold := s.fold as IconButton
		var folding: bool = folded and fold != null
		var current := &""
		for id: StringName in s.ids:
			var shown: bool = _shown.get(id, true)
			(_buttons[id] as IconButton).visible = shown and not folding
			any = any or shown
			if is_on(id):
				current = id
		if fold:
			fold.visible = folding and any
			fold.selected = current != &""
			var face: StringName = current if current != &"" else s.ids[0]
			fold.icon_name = _items[face].icon
			fold.label = tr(_items[face].text)
			fold.accessibility_description = tr(_items[face].text)
		if s.rule:
			_turn_rule(s)
			(s.rule as Control).visible = any and any_before
		any_before = any_before or any
	_regrid()
	_restop()


## The rule before section `s` lies across the group: turn() may have
## come since.
func _turn_rule(s: Dictionary) -> void:
	if (s.rule is HSeparator) == vertical:
		return
	var old := s.rule as Separator
	s.rule = _rule()
	old.replace_by(s.rule)
	old.queue_free()


func _rule() -> Separator:
	return HSeparator.new() if vertical else VSeparator.new()


func _regrid() -> void:
	for s: Dictionary in _sections:
		var grid := s.grid as GridContainer
		var count := 0
		for c in grid.get_children():
			count += 1 if (c as Control).visible else 0
		grid.columns = across if vertical else maxi(1, count)
		grid.visible = count > 0
		# Down a column every tool is as wide as the widest, across sections.
		var fill := Control.SIZE_EXPAND_FILL if vertical else Control.SIZE_FILL
		grid.size_flags_horizontal = fill
		for b in grid.get_children():
			(b as Control).size_flags_horizontal = fill


func _relabel() -> void:
	for id: StringName in _buttons:
		var b := _buttons[id] as IconButton
		if _items[id].icon_only:
			continue
		b.stacked = labels == Labels.UNDER
		b.label = tr(_items[id].text)
		b.label_shown = labels != Labels.NONE
	for f: IconButton in _folds():
		f.stacked = labels == Labels.UNDER
		f.label_shown = labels != Labels.NONE
	if not _sections.is_empty():
		_refold()


## One tab stop: the focused tool, else the first in use, else the first.
func _restop() -> void:
	var all := reachable()
	if all.is_empty():
		return
	var stop: IconButton = _stop if _stop in all and _stop.has_focus() else null
	if stop == null:
		for b in all:
			if b.selected:
				stop = b
				break
	_set_stop(stop if stop else all[0])


func _set_stop(stop: IconButton) -> void:
	_stop = stop
	for b: IconButton in _buttons.values() + _folds():
		b.focus_mode = Control.FOCUS_ALL if b == stop else Control.FOCUS_CLICK


## The arrows along the group (and a gamepad's D-pad, which drives the
## same ui_* actions) step through it; Home and End jump to its ends. Past
## either end, and across a one-wide group, they move on as anywhere else
## (Godot's own focus neighbours), so a gamepad never gets stuck inside.
func _key(event: InputEvent, from: IconButton) -> void:
	var all := reachable()
	var at := all.find(from)
	if at < 0:
		return
	var sideways := not vertical or across > 1
	var to := -1
	if event.is_action_pressed(&"ui_down" if vertical else &"ui_right", true) \
			or (vertical and sideways and event.is_action_pressed(&"ui_right", true)):
		to = at + 1
	elif event.is_action_pressed(&"ui_up" if vertical else &"ui_left", true) \
			or (vertical and sideways and event.is_action_pressed(&"ui_left", true)):
		to = at - 1
	elif event is InputEventKey and event.is_pressed() and (event as InputEventKey).keycode in [KEY_HOME, KEY_END]:
		to = 0 if (event as InputEventKey).keycode == KEY_HOME else all.size() - 1
	if to < 0 or to >= all.size():
		return
	all[to].grab_focus()
	accept_event()


func _open_fold(at: int) -> void:
	var s := _sections[at]
	var items: Array = []
	for id: StringName in s.ids:
		if _shown.get(id, true):
			items.append({id = id, text = _items[id].text, icon = _items[id].icon, checked = is_on(id)})
	menu = Menu.make(items, tr(s.fold_title))
	menu.picked.connect(func(id: StringName) -> void: picked.emit(id))
	menu.open_at(s.fold)
