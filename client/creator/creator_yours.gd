class_name CreatorYours
extends RefCounted
## The open space's "Make it yours" list (docs/creating.md): what to change
## first in a space made from a finished template. go() takes the person to
## the thing a line is about, and a line ticks itself once that thing has
## changed since the space was opened; ticks are kept in project.json, and a
## line can be ticked or unticked by hand.

## Something a view shows changed.
signal changed
## A line about the game: open its set-up.
signal game_wanted

## [{text, done}] ready to show; the template's own lines are in `_lines`.
var lines: Array[Dictionary] = []
## Put away for good (project.json remembers).
var away := true
## Up by one for each space opened: a view starts afresh.
var opens := 0

var _project: CreatorProject
var _tools: CreatorTools
var _lines: Array = []
var _start: Array[int] = []  # what each line's thing looked like at the start


func _init(project: CreatorProject, tools: CreatorTools) -> void:
	_project = project
	_tools = tools


## The space just opened: its template's list, and how far it is.
func reset() -> void:
	var m := _project.projects.meta(_project.id)
	_lines = CreatorTemplates.find(String(m.get("template", ""))).get("yours", [])
	away = bool(m.get("yours_away", false)) or _lines.is_empty()
	var done: Array = m.get("done", [])
	opens += 1
	lines.clear()
	_start.clear()
	for i in _lines.size():
		lines.append({text = String(_lines[i].text), done = i in done})
		_start.append(_look(_lines[i]))


func clear() -> void:
	lines.clear()
	_lines = []
	away = true


func done_count() -> int:
	return lines.reduce(func(n: int, l: Dictionary) -> int: return n + int(l.done), 0)


## Something in the space changed: ticks the lines whose thing did.
func check() -> void:
	if away:
		return
	var ticked := false
	for i in lines.size():
		if not lines[i].done and _look(_lines[i]) != _start[i]:
			lines[i].done = true
			ticked = true
	if ticked:
		_keep()


## Selects the piece, opens the game's set-up or picks the blocks tool.
func go(i: int) -> void:
	var line: Dictionary = _lines[i]
	if line.has("game"):
		game_wanted.emit()
	elif line.has("tool"):
		_tools.deselect()
		_tools.set_tool(CreatorTools.Tool.BLOCKS)
	else:
		var name := _piece_for(line)
		_tools.set_tool(CreatorTools.Tool.PIECES)
		if name != "":
			_tools.piece_tool.select(name)


func toggle(i: int) -> void:
	lines[i].done = not lines[i].done
	if not lines[i].done:
		_start[i] = _look(_lines[i])  # unticked by hand: the next change ticks it again
	_keep()


func put_away(on := true) -> void:
	away = on
	_keep()


func _keep() -> void:
	var done := range(lines.size()).filter(func(i: int) -> bool: return lines[i].done)
	_project.projects.set_yours(_project.id, done, away)
	changed.emit()


## The line's piece, or another of its kind once that one is gone ("" when
## none is left: the Pieces tool still opens).
func _piece_for(line: Dictionary) -> String:
	var name := String(line.piece)
	if _tools.pieces.has(name):
		return name
	var others := _of_kind(String(line.kind))
	return String(others[0].name) if not others.is_empty() else ""


func _of_kind(kind: String) -> Array:
	return _tools.pieces.pieces().filter(func(p: Variant) -> bool: return p is Dictionary and p.get("kind") == kind)


## A number that changes when the line's thing does: the pieces of its kind
## (moved, changed, added or gone), a setting of the game, or the cubes.
func _look(line: Dictionary) -> int:
	if _tools.pieces == null:
		return 0
	if line.has("tool"):
		return _tools.history.world_steps
	if line.has("game"):
		var at: Variant = _tools.pieces.doc.get("game", {})
		for key in String(line.game).split("."):
			at = (at as Dictionary).get(key) if at is Dictionary else null
		return str(at).hash()
	return str(_of_kind(String(line.kind))).hash()
