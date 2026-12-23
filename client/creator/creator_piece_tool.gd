class_name CreatorPieceTool
extends RefCounted
## The editor's piece handling (docs/creating.md): placing a piece chosen in
## the Pieces sheet where the creator taps (one that hangs goes flat on the wall
## tapped), picking a piece by its preview or
## marker, dragging it over the ground (it lands on the cubes under the
## pointer, on a 25 cm grid), turning, raising, renaming, copying and deleting
## it, and changing its settings. Every change goes through the editor's
## history (one undo step each; quick repeats of the same setting merge) and
## redraws only that piece's preview.
##
## CreatorModel owns it and listens to `edited` to save and recheck.

## The pieces changed (the model saves, checks and redraws the view).
signal edited

## Raise and lower step, metres.
const RAISE_M := 0.25
## A copy lands this far beside the original.
const COPY_OFFSET := Vector3(1.0, 0.0, 1.0)
## How far below its middle a hanging piece's bottom edge is, as a share of its
## longer side: about half of a picture as wide as most are.
const HANG_MIDDLE := 0.35

var pieces: CreatorPieces
var game: CreatorGame
var history: CreatorHistory
var markers: CreatorMarkers
var edit: CreatorEdit
var cam: CreatorCamera
## The piece the inspector shows, or "".
var selected := ""
## A kind waiting to be placed by the next tap, or "".
var placing := ""
## Settings the waiting piece starts with, besides its kind's own.
var placing_settings := {}
## The piece being dragged, or "".
var dragging := ""
## A place setting waiting for a tap in the world: {} or {key, index}
## (index -1: a place setting; -2: a new item of a list of places; 0 and up:
## that item).
var point_pick := {}
var _grab := Vector3.ZERO


func reset(p: CreatorPieces, h: CreatorHistory, g: CreatorGame = null) -> void:
	pieces = p
	history = h
	game = g
	selected = ""
	placing = ""
	dragging = ""
	redraw()


func redraw() -> void:
	if markers and pieces:
		markers.sync(pieces)
		markers.select(selected)


func select(name: String) -> void:
	selected = name if pieces and pieces.has(name) else ""
	point_pick = {}
	if markers:
		markers.select(selected)


func start_placing(kind: String, settings := {}) -> void:
	placing = kind if pieces and pieces.lib.has(kind) else ""
	placing_settings = settings
	point_pick = {}


## The piece under screen point `at`, or "".
func pick_at(at: Vector2) -> String:
	if cam == null or markers == null or edit.world == null:
		return ""
	var r := cam.ray(at)
	var h: Dictionary = edit.world.pick(edit.visible_layers, r[0], r[1], CreatorEdit.REACH_M)
	var before := float(h.distance) + 0.3 if h.get("hit", false) else INF
	return markers.pick(r[0], r[1], CreatorEdit.REACH_M, before, CreatorEdit.HANDLE_GRAB_PX,
		cam.camera.unproject_position, at)


## The wall under screen point `at` for a piece that hangs: {at, out, floor_y}
## (CreatorPieces.hang), or {} where there is no wall in front.
func wall_at(at: Vector2) -> Dictionary:
	if cam == null or edit.world == null:
		return {}
	var r := cam.ray(at)
	var h: Dictionary = edit.world.pick(edit.visible_layers, r[0], r[1], CreatorEdit.REACH_M)
	if not h.get("hit", false) or absf(Vector3(h.normal).y) > 0.5:
		return {}
	var p: Vector3 = r[0] + r[1] * float(h.distance)
	var out := Vector3(h.normal)
	var down: Dictionary = edit.world.pick(edit.visible_layers, p + out * 0.3, Vector3.DOWN, 64.0)
	return {at = p, out = out, floor_y = p.y - float(down.distance) if down.get("hit", false) else 0.0}


## Hangs `name` with its middle at `wall`.
func _hang(name: String, wall: Dictionary) -> void:
	var middle: Vector3 = wall.at
	if String(pieces.hangs(name)) != "":
		middle.y -= HANG_MIDDLE * float(pieces.settings(name).get("size", 0.0))
	pieces.hang(name, middle, wall.out, wall.floor_y)


## Where a piece would stand for screen point `at`: on the cubes or the
## grid under the pointer; null over the sky.
func ground_at(at: Vector2) -> Variant:
	if cam == null or edit.world == null:
		return null
	var r := cam.ray(at)
	var h: Dictionary = edit.world.pick(edit.visible_layers, r[0], r[1], CreatorEdit.REACH_M)
	if h.get("hit", false):
		var p: Vector3 = r[0] + r[1] * float(h.distance)
		var n: Vector3 = Vector3(h.normal)
		if n.y > 0.5:
			return p
		# A wall: stand on whatever is below, just in front of it.
		var front := p + n * 0.3
		var down: Dictionary = edit.world.pick(edit.visible_layers, front, Vector3.DOWN, 64.0)
		return front + Vector3.DOWN * float(down.distance) if down.get("hit", false) else front
	if edit.grid:
		return edit.grid.hit(r[0], r[1])
	return null


## A tap: places the waiting kind, else picks the piece there (or none).
## True when it placed one.
func tap(at: Vector2) -> bool:
	if not point_pick.is_empty():
		var p: Variant = ground_at(at)
		if p != null:
			_set_point(CreatorPieces.point(CreatorPieces.snap(p)))
		return p != null
	if placing != "":
		var hangs: bool = pieces.lib.template(placing).has("hangs")
		var wall := wall_at(at) if hangs else {}
		var g: Variant = ground_at(at)
		if g == null:
			return false
		history.before_pieces()
		var name := pieces.add(placing, g, _facing())
		placing = ""
		if name == "":
			return false
		for key: String in placing_settings:
			pieces.set_setting(name, key, placing_settings[key])
		if not wall.is_empty():
			_hang(name, wall)
		if game:
			game.placed(name)
		selected = name
		_changed()
		return true
	select(pick_at(at))
	return false


## A drag starts: grabs the piece under the pointer. True when it did.
func begin(at: Vector2) -> bool:
	var name := pick_at(at)
	if name == "":
		return false
	var g: Variant = ground_at(at)
	_grab = pieces.position_of(name) - (g as Vector3) if g != null else Vector3.ZERO
	_grab.y = 0.0
	history.before_pieces()
	dragging = name
	select(name)
	return true


func drag(at: Vector2) -> void:
	if dragging == "":
		return
	var wall := wall_at(at) if pieces.hangs(dragging) != null else {}
	var g: Variant = ground_at(at)
	if g == null:
		return
	var before := [pieces.position_of(dragging), pieces.yaw_of(dragging), pieces.settings(dragging)]
	if wall.is_empty():
		pieces.move(dragging, (g as Vector3) + _grab)
	else:
		_hang(dragging, wall)
	if [pieces.position_of(dragging), pieces.yaw_of(dragging), pieces.settings(dragging)] != before:
		if markers:
			markers.sync(pieces, dragging)
			markers.select(selected)
		edited.emit()


func end() -> void:
	if dragging == "":
		return
	dragging = ""
	_changed()


## The next tap sets place setting `key` (see point_pick).
func pick_point(key: String, index: int) -> void:
	point_pick = {key = key, index = index} if selected != "" else {}


func _set_point(at: Array) -> void:
	var key: String = point_pick.key
	var index: int = point_pick.index
	point_pick = {}
	if selected == "":
		return
	if index == -1:
		set_setting(key, at)
		return
	var list: Array = (pieces.settings(selected).get(key, []) as Array).duplicate(true)
	if index >= 0 and index < list.size():
		list[index] = at
	else:
		list.append(at)
	set_setting(key, list)


## What a looks, sound, spawn, piece, team, who or counter setting `p` may
## name: [{id, text}]. A line's who field also carries its `roles`
## (CreatorLines).
func choices(p: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	match String(p.get("type", "")):
		"avatar":
			var names := AvatarCatalog.names()
			names.sort()
			for n: StringName in names:
				out.append({id = "builtin:%s" % n, text = String(n).capitalize(), data = true})
		"sound":
			for n: String in CreatorLibrary.SOUNDS:
				out.append({id = n, text = CreatorLibrary.SOUNDS[n]})
		"spawn":
			for s in pieces.spawn_points():
				out.append({id = s.name, text = s.title, data = true})
		"piece":
			for n in pieces.pieces_for(p.get("kinds", []), String(p.get("answers", "")), String(p.get("event", ""))):
				out.append({id = n, text = pieces.label(n), data = true})
		"team":
			out = _teams()
		"who":
			var lines := CreatorLines.new(pieces)
			var roles: Dictionary = p.get("roles", {player = true, team = true})
			for who: String in p.get("choices", []):
				if who == "teams":
					out.append_array(_teams())
				elif lines.who_fits(who, roles) and not (who == "team" and pieces.teams().is_empty() and not roles.get("found", false)):
					out.append({id = who, text = lines.who_title(who, roles)})
		"counter":
			for c in pieces.counters():
				out.append({id = c, text = pieces.counter_title(c), data = true})
	return out


func _teams() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in pieces.teams().size():
		var id := "team%d" % (i + 1)
		out.append({id = id, text = pieces.team_name(id), data = true})
	return out


func set_setting(key: String, value: Variant) -> void:
	if selected == "":
		return
	history.before_pieces("%s.%s" % [selected, key])
	pieces.set_setting(selected, key, value)
	_changed()


## Lets the maker pick a photo for setting `key` of the selected piece, which
## gets it even if another one is selected by the time it is in.
func choose_photo(key: String, photos: CreatorPhotos) -> void:
	var name := selected
	var here := pieces
	var file := await photos.choose()
	if file == "" or pieces != here or not pieces.has(name):
		return
	history.before_pieces()
	pieces.set_setting(name, key, file)
	_changed()


func rename(to: String) -> String:
	if selected == "" or CreatorPieces.clean_name(to) == selected:
		return ""
	var before := pieces.snapshot()
	var why := pieces.rename(selected, to)
	if why != "":
		return why
	history.before_pieces("", before)
	selected = CreatorPieces.clean_name(to)
	_changed()
	return ""


func turn(by: int) -> void:
	if selected == "":
		return
	history.before_pieces("%s.turn" % selected)
	pieces.turn_step(selected, by)
	_changed()


func raise(by: int) -> void:
	if selected == "":
		return
	history.before_pieces("%s.raise" % selected)
	var how: Variant = pieces.hangs(selected)
	if how is String and how != "":
		var p := pieces.lib.param(pieces.kind_of(selected), how)
		pieces.set_setting(selected, how, clampf(float(pieces.settings(selected)[how]) + RAISE_M * by, float(p.min), float(p.max)))
	else:
		pieces.move(selected, pieces.position_of(selected) + Vector3.UP * RAISE_M * by)
	_changed()


## Puts the selected piece at `at` (the camera's focus, Move here).
func move_to(at: Vector3) -> void:
	if selected == "":
		return
	history.before_pieces()
	pieces.move(selected, at)
	_changed()


func duplicate_selected() -> void:
	if selected == "":
		return
	history.before_pieces()
	var offset := COPY_OFFSET
	if pieces.hangs(selected) != null:  # along the wall, clear of the first
		offset = Vector3.RIGHT.rotated(Vector3.UP, deg_to_rad(pieces.yaw_of(selected))) \
			* (float(pieces.settings(selected).get("size", 2.0)) + COPY_OFFSET.x)
	var name := pieces.duplicate_piece(selected, offset)
	if name != "":
		selected = name
	_changed()


func remove_selected() -> void:
	if selected == "" or pieces.is_fixed(selected):
		return
	history.before_pieces()
	pieces.remove(selected)
	selected = ""
	_changed()


## After undo or redo: the views follow the pieces.
func after_history() -> void:
	if selected != "" and not pieces.has(selected):
		selected = ""
	redraw()


func _changed() -> void:
	redraw()
	edited.emit()


## New pieces face the camera.
func _facing() -> float:
	return fposmod(roundf(rad_to_deg(cam.yaw) / 90.0) * 90.0, 360.0) if cam else 0.0
