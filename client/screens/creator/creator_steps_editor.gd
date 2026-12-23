class_name CreatorStepsEditor
extends RefCounted
## The When/Then editor (docs/pieces.md): a button's, pad's or timer's lines,
## "When pressed, then …", up to six. Each line is one of steps.json's steps
## (open a door, play a sound, show a notice, take the visitor to a spawn
## point, ...) with that step's own settings, made by the same param controls
## as the rest of the inspector. Lines that need a visitor (teleport, add to a
## score) are offered only where there is one (the param says "player"). Lines
## move up and down and can be removed.

var fields: CreatorParamFields


func _init(f: CreatorParamFields) -> void:
	fields = f


func field(p: Dictionary, title: String, value: Array, set_value: Callable) -> Control:
	var lines: Array = value.duplicate(true)
	var lib := fields.model.tools.piece_tool.pieces.lib
	var box := B.vbox(&"xs", [Text.heading(title)])
	if lines.is_empty():
		box.add_child(Text.wrapped(tr("Nothing happens yet. Add what happens, in order."), &"caption"))
	for i in lines.size():
		box.add_child(_line(lib, p, lines, i, set_value))
	var most := int(p.get("max_items", Contract.MAX_PIECE_STEPS))
	var add := B.button(tr("Add what happens"), &"outline")
	B.icon(add, &"plus", 18)
	add.name = "AddStep"
	add.disabled = lines.size() >= most
	add.pressed.connect(func() -> void:
		var menu := Menu.make(_step_items(lib, p, ""), tr("Then"))
		menu.picked.connect(func(id: StringName) -> void:
			lines.append(new_step(lib, String(id)))
			_save(lines, set_value))
		menu.open_at(add))
	box.add_child(add)
	return box


func _line(lib: CreatorLibrary, p: Dictionary, lines: Array, i: int, set_value: Callable) -> Control:
	var step: Dictionary = lines[i]
	var sd: Dictionary = lib.steps.get(String(step.get("do", "")), {})
	var kind := B.button(tr(String(sd.get("title", step.get("do", "")))), &"plain")
	B.icon(kind, &"chevron-down", 18)
	kind.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	kind.alignment = HORIZONTAL_ALIGNMENT_LEFT
	kind.pressed.connect(func() -> void:
		var menu := Menu.make(_step_items(lib, p, String(step.get("do", ""))), tr("Then"))
		menu.picked.connect(func(id: StringName) -> void:
			if String(id) != step.get("do"):
				lines[i] = new_step(lib, String(id))
				_save(lines, set_value))
		menu.open_at(kind))
	var up := IconButton.make(&"arrow-up", tr("Earlier"), func() -> void: _swap(lines, i, i - 1, set_value))
	up.disabled = i == 0
	var down := IconButton.make(&"arrow-down", tr("Later"), func() -> void: _swap(lines, i, i + 1, set_value))
	down.disabled = i == lines.size() - 1
	var drop := IconButton.make(&"trash-2", tr("Remove"), func() -> void:
		lines.remove_at(i)
		_save(lines, set_value))
	var head := B.hbox(&"xs", [Text.muted(tr("Then") if i == 0 else tr("and")), B.expand(kind), up, down, drop])
	var box := B.vbox(&"xxs", [head])
	for f: Dictionary in sd.get("fields", []):
		if f.type == "who" and not _in_game():
			continue
		var fname := String(f.name)
		box.add_child(fields.field(f, step.get(fname, f.get("default")), func(v: Variant) -> void:
			step[fname] = v
			set_value.call(lines.duplicate(true))))
	var card := B.card(B.inset(box, &"sm"), &"Card")
	card.name = "Step%d" % i
	return card


## Menu items for the steps a line may be: those needing a visitor only
## where there is one, those about scores and rounds only in a game;
## `current` checked.
func _step_items(lib: CreatorLibrary, p: Dictionary, current: String) -> Array:
	var items: Array = []
	for name: String in lib.steps:
		var sd: Dictionary = lib.steps[name]
		if sd.get("player", false) and not p.get("player", false):
			continue
		if sd.get("game", false) and not _in_game():
			continue
		items.append({id = StringName(name), text = tr(String(sd.title)), checked = name == current})
	return items


func _in_game() -> bool:
	return not fields.model.tools.piece_tool.pieces.game().is_empty()


## A new line of step `name` with its fields' defaults (an optional one is
## left out until it is picked).
static func new_step(lib: CreatorLibrary, name: String) -> Dictionary:
	var step := {"do": name}
	for f: Dictionary in (lib.steps.get(name, {}) as Dictionary).get("fields", []):
		if not f.get("optional", false):
			step[String(f.name)] = f.get("default")
	return step


func _swap(lines: Array, a: int, b: int, set_value: Callable) -> void:
	if b < 0 or b >= lines.size():
		return
	var t: Variant = lines[a]
	lines[a] = lines[b]
	lines[b] = t
	_save(lines, set_value)


func _save(lines: Array, set_value: Callable) -> void:
	set_value.call(lines.duplicate(true))
	fields.rebuild.call()
