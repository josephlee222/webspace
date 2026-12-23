class_name CreatorHistory
extends RefCounted
## The editor's undo: cube edits and piece edits in the order they were made.
## Cube steps live in the WebspaceVoxelWorld (C++, per-brick run lengths); this
## keeps a mark per world step and a snapshot of the pieces before each piece
## edit (CreatorPieces.snapshot), and walks them back and forth together. A
## world step the world dropped (its 200-step or 64 MB limit, a layer added or
## removed) is skipped.

const MAX_STEPS := 200
## Piece edits with the same tag this close together are one step (typing
## a sign's text, dragging a slider).
const MERGE_MS := 1500
const WORLD := &"world"

var world: WebspaceVoxelWorld
var pieces: CreatorPieces
var _done: Array = []  # WORLD or {pieces: snapshot, tag, at}
var _undone: Array = []
## Edits that changed cubes since the space opened.
var world_steps := 0


func reset(w: WebspaceVoxelWorld, p: CreatorPieces) -> void:
	world = w
	pieces = p
	_done.clear()
	_undone.clear()
	world_steps = 0


## A world step was just made (an edit that changed cubes).
func world_step() -> void:
	world_steps += 1
	_push(WORLD)


## Call before changing pieces (or after, with the snapshot taken before);
## `tag` merges quick repeats into one step.
func before_pieces(tag := "", snap := {}) -> void:
	var now := Time.get_ticks_msec()
	if tag != "" and not _done.is_empty() and _done[-1] is Dictionary and _done[-1].tag == tag \
			and now - int(_done[-1].at) < MERGE_MS:
		_done[-1].at = now
		_undone.clear()
		return
	_push({pieces = snap if not snap.is_empty() else pieces.snapshot(), tag = tag, at = now})


func can_undo() -> bool:
	for e: Variant in _done:
		if e is Dictionary or world.can_undo():
			return true
	return false


func can_redo() -> bool:
	return not _undone.is_empty()


## Undoes the last step: what it changed ("world", "pieces" or "").
func undo() -> String:
	while not _done.is_empty():
		var e: Variant = _done.pop_back()
		if e is Dictionary:
			_undone.append({pieces = pieces.snapshot(), tag = "", at = 0})
			pieces.restore(e.pieces)
			return "pieces"
		if world.undo():
			_undone.append(WORLD)
			return "world"
	return ""


func redo() -> String:
	while not _undone.is_empty():
		var e: Variant = _undone.pop_back()
		if e is Dictionary:
			_done.append({pieces = pieces.snapshot(), tag = "", at = 0})
			pieces.restore(e.pieces)
			return "pieces"
		if world.redo():
			_done.append(WORLD)
			return "world"
	return ""


func _push(e: Variant) -> void:
	_done.append(e)
	_undone.clear()
	if _done.size() > MAX_STEPS:
		_done.pop_front()
