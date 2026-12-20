class_name BuildHistory
extends RefCounted
## Undo and redo for the build view (0.4.0 M20.22): each step is the cells
## one tap or one painted line changed, with their colours before and
## after. Undo sends the colours before as new edits (the room keeps no
## history of its own), redo the colours after. At most MAX_STEPS steps;
## a new edit after an undo drops the steps that were undone.

const MAX_STEPS := 64

## Each step: {cells: Array[Vector3i], before: PackedByteArray, after: PackedByteArray}.
var steps: Array[Dictionary] = []
## Steps before this index are done; the rest were undone.
var at := 0

var _open := -1  # the step a painted line adds to, or -1


## Remembers that `cells` went from `before` to `after` (same lengths). A
## line being painted (begin_line) keeps adding to one step.
func record(cells: Array[Vector3i], before: PackedByteArray, after: PackedByteArray) -> void:
	if cells.is_empty():
		return
	if _open >= 0 and _open == at - 1:
		var s: Dictionary = steps[_open]
		var known_cells: Array[Vector3i] = s.cells
		var was: PackedByteArray = s.before
		var now: PackedByteArray = s.after
		for i in cells.size():
			var known := known_cells.find(cells[i])
			if known >= 0:
				now[known] = after[i]  # painted over: keep the first colour before
			else:
				known_cells.append(cells[i])
				was.append(before[i])
				now.append(after[i])
		s.cells = known_cells
		s.before = was
		s.after = now
		return
	steps.resize(at)
	var own: Array[Vector3i] = cells.duplicate()
	steps.append({cells = own, before = before.duplicate(), after = after.duplicate()})
	if steps.size() > MAX_STEPS:
		steps.remove_at(0)
	at = steps.size()
	if _open == -2:
		_open = at - 1


## A painted line starts: what it records until end_line is one step.
func begin_line() -> void:
	_open = -2


func end_line() -> void:
	_open = -1


func can_undo() -> bool:
	return at > 0


func can_redo() -> bool:
	return at < steps.size()


## The step to take back ({cells, colours}: the colours before), or {}.
func undo() -> Dictionary:
	end_line()
	if not can_undo():
		return {}
	at -= 1
	return {cells = steps[at].cells, colours = steps[at].before}


## The step to do again ({cells, colours}: the colours after), or {}.
func redo() -> Dictionary:
	end_line()
	if not can_redo():
		return {}
	at += 1
	return {cells = steps[at - 1].cells, colours = steps[at - 1].after}


func clear() -> void:
	steps.clear()
	at = 0
	_open = -1
