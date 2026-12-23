class_name CreatorTools
extends RefCounted
## The editor's tools at work (docs/creating.md): which tool is on, what the
## pointer does with it, the box or stamp it shows (CreatorGhost), the mirror
## and the grid plane, and one undo for cubes and pieces. The work itself is
## in CreatorEdit (cubes), CreatorSelect (selections and stamps) and
## CreatorPieceTool (pieces).

## Something a view shows changed.
signal changed

enum Tool { BLOCKS, PAINT, SELECT, PIECES, STAMPS, GAME }

## Grid plane limits, metres.
const PLANE_MIN := -32.0
const PLANE_MAX := 96.0

var project: CreatorProject
var layers: CreatorLayers
var edit: CreatorEdit
var select: CreatorSelect
var pieces: CreatorPieces
var piece_tool := CreatorPieceTool.new()
var history := CreatorHistory.new()
var game := CreatorGame.new()
var photos := CreatorPhotos.new()
var stage: CreatorStage
var cam: CreatorCamera
var tool := Tool.BLOCKS
## -1 off, 0 across x, 2 across z; the line runs through `mirror_at`.
var mirror_axis := -1
var mirror_at := 0.0
var plane_height := 0.0
## What the pointer is over (CreatorEdit.target()), or {}.
var hover := {}
## The stamp the Stamps tool writes ("" before one is chosen).
var stamp_name := ""

var _stamps: CreatorStamps


func _init(p: CreatorProject, l: CreatorLayers, e: CreatorEdit) -> void:
	project = p
	layers = l
	edit = e
	select = CreatorSelect.new(e)
	piece_tool.edit = e
	piece_tool.edited.connect(_after_pieces)
	game.edited.connect(_after_game)
	layers.chosen.connect(_on_layer_chosen)
	layers.dropped.connect(update_ghost)


## A project just opened.
func reset() -> void:
	pieces = CreatorPieces.new(project.source.doc)
	history.reset(project.source.world, pieces)
	piece_tool.markers = stage.markers if stage else null
	photos.open(project.source.dir)
	if stage:
		stage.markers.use_photos(photos)
		if not stage.markers.picture_ready.is_connected(piece_tool.redraw):
			stage.markers.picture_ready.connect(piece_tool.redraw)
	piece_tool.cam = cam
	game.reset(pieces, history)
	piece_tool.reset(pieces, history, game)
	select.clear()
	_apply_mirror()  # the mirror stays on from one project to the next


## The project closed.
func clear() -> void:
	edit.cancel()
	select.clear()
	pieces = null
	photos.open("")
	game.reset(null, null)
	piece_tool.selected = ""
	piece_tool.placing = ""
	hover = {}


func _on_layer_chosen() -> void:
	_apply_mirror()
	place_grid()
	update_ghost()


# --- which tool ------------------------------------------------------------

func set_tool(t: Tool) -> void:
	tool = t
	edit.painting = t == Tool.PAINT
	edit.cancel()
	edit.picking = false
	if t != Tool.PIECES and t != Tool.GAME:
		piece_tool.placing = ""
	if not picks_pieces():
		piece_tool.select("")
	update_ghost()
	changed.emit()


## Taps pick and move pieces with this tool.
func picks_pieces() -> bool:
	return tool in [Tool.SELECT, Tool.PIECES, Tool.GAME]


func set_shape(s: CreatorEdit.Shape) -> void:
	edit.shape = s
	edit.cancel()
	if tool != Tool.BLOCKS:
		set_tool(Tool.BLOCKS)
	update_ghost()
	changed.emit()


func set_paint(p: CreatorEdit.Paint) -> void:
	edit.paint = p
	changed.emit()


func toggle_erase() -> void:
	edit.erase = not edit.erase
	edit.cancel()
	if tool == Tool.PAINT:
		set_tool(Tool.BLOCKS)
	update_ghost()
	changed.emit()


func toggle_picking() -> void:
	edit.picking = not edit.picking
	changed.emit()


## Mirror off, across x, across z, off again; through the camera's focus.
func cycle_mirror() -> void:
	mirror_axis = {-1: 0, 0: 2, 2: -1}[mirror_axis]
	_apply_mirror()
	changed.emit()


func _apply_mirror() -> void:
	if project.source == null:
		return
	if mirror_axis < 0:
		project.source.world.set_mirror(-1, 0)
		return
	var v := project.source.world.layer_voxel(edit.layer)
	var o := project.source.world.layer_origin(edit.layer)
	var plane2 := roundi(2.0 * (cam.focus[mirror_axis] - o[mirror_axis]) / v) if cam else 0
	mirror_at = o[mirror_axis] + plane2 * v * 0.5
	project.source.world.set_mirror(mirror_axis, plane2)


## Raises (+1) or lowers (-1) the grid plane by one cube of the layer.
func step_plane(by: int) -> void:
	if project.source == null:
		return
	var v := project.source.world.layer_voxel(edit.layer)
	plane_height = clampf(snappedf(plane_height + by * v, v), PLANE_MIN, PLANE_MAX)
	place_grid()
	changed.emit()


func place_grid() -> void:
	if stage and project.source:
		stage.grid.place(plane_height, project.source.world.layer_voxel(edit.layer), cam.focus if cam else Vector3.ZERO)


# --- pointer -------------------------------------------------------------

## The pointer moved over the world with no button down (desktop).
func pointer_moved(at: Vector2) -> void:
	if edit.stroke.is_empty() and edit.grabbed == CreatorEdit.Handle.NONE and select.dragging == "":
		hover = _target(at)
		update_ghost()


## The pointer left the world (onto a panel): nothing to aim at.
func pointer_left() -> void:
	hover = {}
	update_ghost()


## A tap or click with the current tool.
func tap(at: Vector2) -> void:
	if not _can_build():
		return
	if picks_pieces():
		if piece_tool.tap(at):
			Haptics.tick()
		elif tool == Tool.SELECT and piece_tool.selected == "" and not _over_selection(at):
			select.clear()
		changed.emit()
		update_ghost()
		return
	var t := _target(at)
	if edit.picking:
		pick_at(at)
		return
	if tool == Tool.STAMPS:
		_after_edit(select.place_stamp(t, layers.entry(edit.layer)))
		_after_stamp()
		return
	if not edit.pending.is_empty():
		commit_box()
		return
	_after_edit(edit.tap(t))
	hover = _target(at)
	update_ghost()


## A right click: erases what is under the pointer whatever the tool.
func erase_at(at: Vector2) -> void:
	if not _can_build() or cam == null:
		return
	var r := cam.ray(at)
	var shape := edit.shape if tool == Tool.BLOCKS else CreatorEdit.Shape.PLACE
	_after_edit(edit.erase_tap(edit.target_as(r[0], r[1], shape, true, false), shape))
	hover = _target(at)
	update_ghost()


## Takes the colour under the pointer (Alt+click, the pipette): cubes of
## the layer only.
func pick_at(at: Vector2) -> void:
	edit.picking = false
	var r := cam.ray(at) if cam else [Vector3.ZERO, Vector3.FORWARD]
	var c := edit.colour_at(edit.target_as(r[0], r[1], edit.shape, false, true)) if project.source else 0
	if c > 0:
		layers.set_colour(c)
		Haptics.tick()
	changed.emit()


## A drag starts: a box handle, else the tool's stroke.
func begin(at: Vector2) -> void:
	if not _can_build():
		return
	if picks_pieces():
		if piece_tool.begin(at):
			Haptics.tick()
		elif tool == Tool.SELECT:
			piece_tool.select("")
			var r := cam.ray(at) if cam else [Vector3.ZERO, Vector3.FORWARD]
			if select.begin(_target(at), r[0], r[1]):
				Haptics.tick()
		update_ghost()
		changed.emit()
		return
	if tool == Tool.STAMPS:
		return
	if not edit.pending.is_empty() and cam and edit.grab(at, cam.camera.unproject_position):
		return
	if not edit.pending.is_empty():
		commit_box()
	if edit.begin(_target(at)):
		Haptics.tick()
	update_ghost()


func drag(at: Vector2) -> void:
	if cam == null:
		return
	var r := cam.ray(at)
	if piece_tool.dragging != "":
		piece_tool.drag(at)
		return
	if select.dragging != "":
		var n := select.drag(r[0], r[1])
		if n > 0:
			Haptics.tick()
		update_ghost()
		changed.emit()
		return
	if edit.grabbed != CreatorEdit.Handle.NONE:
		edit.move_handle(r[0], r[1])
	else:
		var before: int = edit.last_count
		edit.drag(r[0], r[1])
		if edit.last_count != before:
			Haptics.tick()
	update_ghost()
	changed.emit()


func end() -> void:
	if piece_tool.dragging != "":
		piece_tool.end()
		return
	if select.dragging != "":
		if select.end():
			_after_edit(1)
		update_ghost()
		changed.emit()
		return
	if edit.grabbed != CreatorEdit.Handle.NONE:
		edit.grabbed = CreatorEdit.Handle.NONE
	else:
		_after_edit(edit.end())
	update_ghost()
	changed.emit()


## Esc, or a second finger: drops what is being drawn.
func cancel() -> bool:
	var any := not edit.stroke.is_empty() or not edit.pending.is_empty() or edit.picking or piece_tool.placing != "" \
		or piece_tool.selected != "" or select.has_selection()
	edit.cancel()
	edit.picking = false
	piece_tool.placing = ""
	piece_tool.select("")
	if select.dragging == "":
		select.clear()
	update_ghost()
	changed.emit()
	return any


func commit_box() -> void:
	_after_edit(edit.commit())
	update_ghost()
	changed.emit()


func has_pending_box() -> bool:
	return not edit.pending.is_empty()


func _target(at: Vector2) -> Dictionary:
	if cam == null or project.source == null:
		return {}
	var r := cam.ray(at)
	if tool != Tool.SELECT and tool != Tool.STAMPS:
		return edit.target(r[0], r[1])
	return edit.target_as(r[0], r[1], CreatorEdit.Shape.PLACE, false, false)  # aim like Place


func _can_build() -> bool:
	return project.source != null and edit.can_edit()


func _after_edit(n: int) -> void:
	if n > 0:
		history.world_step()
		project.edited_layer(edit.layer)
		Haptics.tick()
	elif n < 0:
		Haptics.refuse()
		Snackbar.say(tr("Too big to do at once: try a smaller shape"), "", Callable(), Snackbar.SHORT)
	changed.emit()


func update_ghost() -> void:
	if stage == null or project.source == null:
		return
	var g := stage.ghost
	var area: Variant = null
	var kind := CreatorGhost.Kind.ERASE if edit.erase and not edit.painting else CreatorGhost.Kind.PLACE
	match tool:
		Tool.SELECT:
			area = select.area()
			kind = CreatorGhost.Kind.SELECT
		Tool.STAMPS:
			area = select.stamp_area(hover) if not edit.picking else null
			kind = CreatorGhost.Kind.PLACE
		Tool.PIECES, Tool.GAME:
			area = null
		_:
			area = edit.preview(hover) if not edit.picking else null
	if area == null:
		g.hide_box()
	else:
		g.show_box(area, kind)
	g.show_handles(edit.handle_points(), cam.eye() if cam else Vector3.ZERO)


# --- select, stamps and pieces -----------------------------------------------

func stamps() -> CreatorStamps:
	if _stamps == null:
		_stamps = CreatorStamps.new()
	return _stamps


## The Stamps tool with stamp `name` (from the Stamps sheet).
func choose_stamp(name: String) -> void:
	var s := stamps().stamp(name)
	if s.is_empty():
		return
	stamp_name = name
	select.set_stamp(s)
	set_tool(Tool.STAMPS)


## R: turns the stamp, the selected piece or the selection.
func turn_thing() -> void:
	if tool == Tool.STAMPS:
		select.turn_stamp()
	elif piece_tool.selected != "":
		piece_tool.turn(1)
	elif tool == Tool.SELECT and _can_build():
		_after_edit(select.turn())
	update_ghost()
	changed.emit()


## Raises (+1) or lowers (-1) the selected piece or the selection.
func raise_thing(by: int) -> void:
	if piece_tool.selected != "":
		piece_tool.raise(by)
	elif tool == Tool.SELECT and _can_build():
		_after_edit(select.nudge(Vector3i(0, by, 0)))
	update_ghost()
	changed.emit()


func copy_selection() -> void:
	if piece_tool.selected != "":
		piece_tool.duplicate_selected()
		return
	if project.source and select.copy(layers.entry(edit.layer)):
		Snackbar.say(tr("Copied %d × %d × %d cubes") % [select.size().x, select.size().z, select.size().y], "",
			Callable(), Snackbar.SHORT)
	changed.emit()


## Pastes what was copied at the pointer `at` (or the camera's focus); it
## stays selected to move.
func paste(at := Vector2(-1, -1)) -> void:
	if not _can_build() or select.clipboard.is_empty():
		return
	var t := _target(at) if at.x >= 0.0 else {}
	var cell: Vector3i = t.cell if not t.is_empty() else edit.cell_at(cam.focus if cam else Vector3.ZERO)
	if tool != Tool.SELECT:
		set_tool(Tool.SELECT)
	_after_edit(select.paste(cell, layers.entry(edit.layer)))
	_after_stamp()


## Delete: the selected piece, else the selected cubes.
func delete_thing() -> void:
	if piece_tool.selected != "":
		piece_tool.remove_selected()
	elif tool == Tool.SELECT and _can_build():
		_after_edit(select.delete())
		select.clear()
	update_ghost()
	changed.emit()


## Saves the selection as a stamp called `title`: "" or why not.
func save_stamp(title: String) -> String:
	var why := select.save_stamp(stamps(), title, layers.entry(edit.layer)) if project.source else "no space open"
	changed.emit()
	return why


func deselect() -> void:
	select.clear()
	piece_tool.select("")
	update_ghost()
	changed.emit()


## Pieces and Game: the next tap places a `kind` with `settings`.
func add_piece(kind: String, settings := {}) -> void:
	if tool != Tool.PIECES and tool != Tool.GAME:
		set_tool(Tool.PIECES)
	piece_tool.start_placing(kind, settings)
	changed.emit()


func selected_piece() -> String:
	return piece_tool.selected


func _over_selection(at: Vector2) -> bool:
	if cam == null:
		return false
	var r := cam.ray(at)
	return select.over(r[0], r[1])


func _after_pieces() -> void:
	if project.source:
		project.edited_doc()


## A change to the game: its teams' colours show on their pieces.
func _after_game() -> void:
	piece_tool.redraw()
	_after_pieces()


## A paste or stamp may have added colours (and glow or water) to the layer.
func _after_stamp() -> void:
	if select.palette_changed and project.source:
		select.palette_changed = false
		project.edited_doc()
		if stage:
			stage.queue_layer(edit.layer)
	update_ghost()
	changed.emit()


# --- history -------------------------------------------------------------

func can_undo() -> bool:
	return project.source != null and history.can_undo()


func can_redo() -> bool:
	return project.source != null and history.can_redo()


func undo() -> void:
	if project.source and edit.stroke.is_empty() and select.dragging == "" and piece_tool.dragging == "":
		_after_history(history.undo())


func redo() -> void:
	if project.source and edit.stroke.is_empty() and select.dragging == "" and piece_tool.dragging == "":
		_after_history(history.redo())


func _after_history(what: String) -> void:
	if what == "pieces":
		piece_tool.after_history()
		_after_pieces()
		return
	if what == "":
		return
	edit.pending = {}
	project.edited_layers()
	update_ghost()
