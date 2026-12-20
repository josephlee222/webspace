class_name CreatorModel
extends ScreenModel
## The editor's data and actions (0.4.0 M23-B, docs/creating.md): one
## project open, its source (CreatorSource: voxspace.json and a
## WebspaceVoxelWorld), the tool, the layer and colour, the camera, saving
## and the local checks. The 3D parts (CreatorStage, CreatorCamera) are
## made by AppCreator, which owns where they sit in the scene; tests give
## their own.
##
## Loading and saving run on WorkerThreadPool tasks (rule 4); tick() each
## frame takes their results, autosaves AUTOSAVE_MS after the first change,
## and reruns the checks when something changed.

## Leave the editor (Back, or the project couldn't open).
signal ended
## Walk here: drop the avatar at `at` facing `yaw` (AppCreator does it).
signal walk_requested(at: Vector3, yaw: float)
## Back to editing from Walk here.
signal walk_end_requested

enum State { CLOSED, LOADING, READY, FAILED }
enum Tool { BLOCKS, PAINT }
enum Saved { SAVED, UNSAVED, SAVING, FAILED }

## Seconds between check runs while something changes.
const CHECK_EVERY := 0.5
## Grid plane limits, metres.
const PLANE_MIN := -32.0
const PLANE_MAX := 96.0
## A new layer's build area, metres either side of the middle and up.
const NEW_LAYER_HALF := 16.0
const NEW_LAYER_UP := 8.0
const LAYER_NAME_MAX := 24
const CUBE_SIZES: Array[float] = [0.125, 0.25, 0.5, 1.0]

var projects := CreatorProjects.new()
var project_id := ""
var title := ""
var source: CreatorSource
var stage: CreatorStage
var cam: CreatorCamera
var edit := CreatorEdit.new()
var state := State.CLOSED
var error := ""
var tool := Tool.BLOCKS
var saved := Saved.SAVED
## -1 off, 0 across x, 2 across z; the line runs through `mirror_at`.
var mirror_axis := -1
var mirror_at := 0.0
## The pipette: the next tap takes a colour.
var picking := false
var plane_height := 0.0
## Layer index -> true for layers hidden in the editor.
var hidden := {}
var problems: Array[Dictionary] = []
var triangles := 0
var budget := CreatorChecks.DEFAULT_TRIANGLES
## Walking the space (AppCreator sets it).
var walking := false
## What the pointer is over (CreatorEdit.target()), or {}.
var hover := {}
## The colour last used on each layer.
var colours := {}

var _load_task := -1
var _loaded: CreatorSource
var _save_task := -1
var _save_error := ""
var _check_wait := 0.0
var _checks_dirty := true
var _hover_at := Vector2(-1, -1)


## Opens project `id`: the source loads on a worker; state LOADING until
## tick() sees it.
func open(id: String) -> void:
	close()
	project_id = id
	var m := projects.meta(id)
	title = String(m.get("title", ""))
	state = State.LOADING
	error = ""
	var dir := projects.source_dir(id)
	_load_task = WorkerThreadPool.add_task(func() -> void: _loaded = CreatorSource.open(dir), false, "Creator open")
	notify_changed()


## Saves (waiting for it: leaving must not lose cubes) and lets go.
func close() -> void:
	if _load_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_load_task)
		_load_task = -1
		_loaded = null
	_wait_save()
	if source and state == State.READY:
		_remember_editor()
		var e := source.save_now()
		if e != "":
			push_warning("creator: could not save %s: %s" % [project_id, e])
		projects.touch(project_id)
	if stage:
		stage.clear()
		stage.ghost.hide_all()
	source = null
	edit.world = null
	edit.cancel()
	state = State.CLOSED
	hover = {}
	problems = []
	notify_changed()


func is_ready() -> bool:
	return state == State.READY


## Each frame: loading and saving results, autosave, checks.
func tick(delta: float) -> void:
	if _load_task >= 0 and WorkerThreadPool.is_task_completed(_load_task):
		WorkerThreadPool.wait_for_task_completion(_load_task)
		_load_task = -1
		_ready(_loaded)
		_loaded = null
	if state != State.READY:
		return
	if _save_task >= 0 and WorkerThreadPool.is_task_completed(_save_task):
		WorkerThreadPool.wait_for_task_completion(_save_task)
		_save_task = -1
		saved = Saved.FAILED if _save_error != "" else (Saved.UNSAVED if source.has_changes() else Saved.SAVED)
		if _save_error == "":
			projects.touch(project_id)
		notify_changed()
	if _save_task < 0 and source.autosave_due():
		save()
	_check_wait -= delta
	if stage and stage.triangles() != triangles:
		triangles = stage.triangles()
		_checks_dirty = true
	if _checks_dirty and _check_wait <= 0.0 and not (stage and stage.busy()):
		_check_wait = CHECK_EVERY
		_checks_dirty = false
		problems = CreatorChecks.run(source.doc, source.world, triangles)
		notify_changed()


## Starts a save on a worker (autosave, or the view asks).
func save() -> void:
	if source == null or _save_task >= 0:
		return
	var s := source.take_save()
	if s.is_empty():
		saved = Saved.SAVED
		notify_changed()
		return
	saved = Saved.SAVING
	_save_task = WorkerThreadPool.add_task(func() -> void: _save_error = CreatorSource.write(s), false, "Creator save")
	notify_changed()


func _wait_save() -> void:
	if _save_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_save_task)
		_save_task = -1


func _ready(src: CreatorSource) -> void:
	if src == null or src.error != "":
		state = State.FAILED
		error = src.error if src else "could not open the space"
		notify_changed()
		return
	source = src
	state = State.READY
	saved = Saved.SAVED
	hidden.clear()
	edit.world = src.world
	edit.locked.clear()
	budget = CreatorChecks.budget(src.doc)
	if stage:
		stage.show_world(src.world)
		edit.grid = stage.grid
		if cam:
			stage.camera = cam.camera
	_restore_editor()
	_sync_layers()
	_checks_dirty = true
	_check_wait = 0.0
	notify_changed()


# --- tools ---------------------------------------------------------------

func set_tool(t: Tool) -> void:
	tool = t
	edit.painting = t == Tool.PAINT
	edit.cancel()
	picking = false
	_update_ghost()
	notify_changed()


func set_shape(s: CreatorEdit.Shape) -> void:
	edit.shape = s
	edit.cancel()
	if tool != Tool.BLOCKS:
		set_tool(Tool.BLOCKS)
	_update_ghost()
	notify_changed()


func set_paint(p: CreatorEdit.Paint) -> void:
	edit.paint = p
	notify_changed()


func toggle_erase() -> void:
	edit.erase = not edit.erase
	edit.cancel()
	if tool == Tool.PAINT:
		set_tool(Tool.BLOCKS)
	_update_ghost()
	notify_changed()


func toggle_picking() -> void:
	picking = not picking
	notify_changed()


## Mirror off, across x, across z, off again; through the camera's focus.
func cycle_mirror() -> void:
	mirror_axis = {-1: 0, 0: 2, 2: -1}[mirror_axis]
	_apply_mirror()
	notify_changed()


func _apply_mirror() -> void:
	if source == null:
		return
	if mirror_axis < 0:
		source.world.set_mirror(-1, 0)
		return
	var v := source.world.layer_voxel(edit.layer)
	var o := source.world.layer_origin(edit.layer)
	var plane2 := roundi(2.0 * (cam.focus[mirror_axis] - o[mirror_axis]) / v) if cam else 0
	mirror_at = o[mirror_axis] + plane2 * v * 0.5
	source.world.set_mirror(mirror_axis, plane2)


## Raises (+1) or lowers (-1) the grid plane by one cube of the layer.
func step_plane(by: int) -> void:
	if source == null:
		return
	var v := source.world.layer_voxel(edit.layer)
	plane_height = clampf(snappedf(plane_height + by * v, v), PLANE_MIN, PLANE_MAX)
	_place_grid()
	notify_changed()


func _place_grid() -> void:
	if stage and source:
		stage.grid.place(plane_height, source.world.layer_voxel(edit.layer), cam.focus if cam else Vector3.ZERO)


# --- pointer -------------------------------------------------------------

## The pointer moved over the world with no button down (desktop).
func pointer_moved(at: Vector2) -> void:
	_hover_at = at
	if edit.stroke.is_empty() and edit.grabbed == CreatorEdit.Handle.NONE:
		hover = _target(at)
		_update_ghost()


func pointer_left() -> void:
	_hover_at = Vector2(-1, -1)
	hover = {}
	_update_ghost()


## A tap or click with the current tool.
func tap(at: Vector2) -> void:
	if not _can_build():
		return
	var t := _target(at)
	if picking:
		pick_at(at)
		return
	if not edit.pending.is_empty():
		commit_box()
		return
	_after_edit(edit.tap(t))
	hover = _target(at)
	_update_ghost()


## A right click: erases what is under the pointer whatever the tool.
func erase_at(at: Vector2) -> void:
	if not _can_build():
		return
	var was := [edit.erase, edit.painting]
	edit.erase = true
	edit.painting = false
	_after_edit(edit.tap(_target(at)))
	edit.erase = was[0]
	edit.painting = was[1]
	hover = _target(at)
	_update_ghost()


## Takes the colour under the pointer (Alt+click, the pipette).
func pick_at(at: Vector2) -> void:
	picking = false
	var was := [edit.erase, edit.painting]
	edit.painting = true  # picks only cubes of the layer
	var c := edit.colour_at(_target(at))
	edit.erase = was[0]
	edit.painting = was[1]
	if c > 0:
		set_colour(c)
		Haptics.tick()
	notify_changed()


## A drag starts: a box handle, else the tool's stroke.
func begin(at: Vector2) -> void:
	if not _can_build():
		return
	if not edit.pending.is_empty() and cam and edit.grab(at, cam.camera.unproject_position):
		return
	if not edit.pending.is_empty():
		commit_box()
	if edit.begin(_target(at)):
		Haptics.tick()
	_update_ghost()


func drag(at: Vector2) -> void:
	if cam == null:
		return
	var r := cam.ray(at)
	if edit.grabbed != CreatorEdit.Handle.NONE:
		edit.move_handle(r[0], r[1])
	else:
		var before: int = edit.last_count
		edit.drag(r[0], r[1])
		if edit.last_count != before:
			Haptics.tick()
	_update_ghost()
	notify_changed()


func end() -> void:
	if edit.grabbed != CreatorEdit.Handle.NONE:
		edit.grabbed = CreatorEdit.Handle.NONE
	else:
		_after_edit(edit.end())
	_update_ghost()
	notify_changed()


## Esc, or a second finger: drops what is being drawn.
func cancel() -> bool:
	var any := not edit.stroke.is_empty() or not edit.pending.is_empty() or picking
	edit.cancel()
	picking = false
	_update_ghost()
	notify_changed()
	return any


func commit_box() -> void:
	_after_edit(edit.commit())
	_update_ghost()
	notify_changed()


func has_pending_box() -> bool:
	return not edit.pending.is_empty()


func _target(at: Vector2) -> Dictionary:
	if cam == null or source == null:
		return {}
	var r := cam.ray(at)
	return edit.target(r[0], r[1])


func _can_build() -> bool:
	return state == State.READY and edit.can_edit()


func _after_edit(n: int) -> void:
	if n > 0:
		source.note_edit(edit.layer)
		if mirror_axis >= 0:
			source.note_edit(edit.layer)
		saved = Saved.UNSAVED
		_checks_dirty = true
		Haptics.tick()
	elif n < 0:
		Haptics.refuse()
		Snackbar.say(tr("Too big to do at once: try a smaller shape"), "", Callable(), Snackbar.SHORT)
	notify_changed()


func _update_ghost() -> void:
	if stage == null or source == null:
		return
	var g := stage.ghost
	var area: Variant = edit.preview(hover) if not picking else null
	if area == null:
		g.hide_box()
	else:
		var kind := CreatorGhost.Kind.ERASE if edit.erase and not edit.painting else CreatorGhost.Kind.PLACE
		g.show_box(area, kind)
	g.show_handles(edit.handle_points(), cam.eye() if cam else Vector3.ZERO)


# --- camera --------------------------------------------------------------

func turn(px: Vector2) -> void:
	if cam:
		cam.turn(px / maxf(Ui.dp(1.0), 0.01))
		_update_ghost()


func zoom(steps: float, at := Vector2(-1, -1)) -> void:
	if cam == null:
		return
	var toward: Variant = null
	if at.x >= 0.0 and source:
		var r := cam.ray(at)
		var h: Dictionary = source.world.pick(edit.visible_layers, r[0], r[1], CreatorEdit.REACH_M)
		if h.get("hit", false):
			toward = r[0] + r[1] * float(h.distance)
	cam.zoom(steps, toward)
	_place_grid()


func pan(px: Vector2, view_height: float) -> void:
	if cam:
		cam.pan(px, view_height)
		_place_grid()


## Flies the camera (WASD QE, a stick).
func fly(move: Vector3, delta: float) -> void:
	if cam and move != Vector3.ZERO:
		cam.fly(move, delta)
		_place_grid()


## Frames the whole space (F, or a double tap with nothing there).
func frame_all() -> void:
	var box: Variant = CreatorChecks.space_box(source.world) if source else null
	if cam and box != null:
		cam.frame(box)
		_place_grid()


## Show me: frames a problem's place.
func show_problem(i: int) -> void:
	if i < 0 or i >= problems.size() or cam == null:
		return
	var where: Variant = problems[i].where
	if where is AABB:
		cam.frame(where)
		_place_grid()
		if stage:
			stage.ghost.show_box(where, CreatorGhost.Kind.SELECT)


## Walk here: the ground under the camera's focus, else the first spawn.
func walk_here() -> void:
	if source == null:
		return
	save()
	var at := Vector3.ZERO
	var found := false
	if cam:
		var h: Dictionary = source.world.pick(edit.visible_layers, cam.focus + Vector3.UP * 60.0, Vector3.DOWN, 200.0)
		if h.get("hit", false):
			at = cam.focus + Vector3.UP * 60.0 + Vector3.DOWN * float(h.distance)
			found = true
	if not found:
		var spawns: Array = source.doc.get("spawns", []) if source.doc.get("spawns") is Array else []
		if not spawns.is_empty() and spawns[0] is Dictionary and spawns[0].get("position") is Array:
			var p: Array = spawns[0].position
			at = Vector3(float(p[0]), float(p[1]), float(p[2]))
	walk_requested.emit(at, cam.yaw if cam else 0.0)


func stop_walking() -> void:
	if walking:
		walk_end_requested.emit()


# --- history -------------------------------------------------------------

func can_undo() -> bool:
	return source != null and source.world.can_undo()


func can_redo() -> bool:
	return source != null and source.world.can_redo()


func undo() -> void:
	if source and edit.stroke.is_empty() and source.world.undo():
		_after_history()


func redo() -> void:
	if source and edit.stroke.is_empty() and source.world.redo():
		_after_history()


func _after_history() -> void:
	edit.pending = {}
	for i in source.world.layer_count():
		source.note_edit(i)  # a step may touch any layer; unchanged files write the same bytes
	saved = Saved.UNSAVED
	_checks_dirty = true
	_update_ghost()
	notify_changed()


# --- layers --------------------------------------------------------------

## [{name, voxel, cubes, visible, locked, collide}] in drawing order.
func layers() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if source == null:
		return out
	var entries: Array = source.doc.get("layers", [])
	for i in source.world.layer_count():
		var e: Dictionary = entries[i] if i < entries.size() and entries[i] is Dictionary else {}
		out.append({name = source.world.layer_name(i), voxel = source.world.layer_voxel(i),
			cubes = source.world.layer_cubes(i), visible = not hidden.has(i), locked = edit.locked.has(i),
			collide = String(e.get("collide", "auto")) != "none"})
	return out


func layer() -> int:
	return edit.layer


func select_layer(i: int) -> void:
	if source == null or i < 0 or i >= source.world.layer_count():
		return
	edit.cancel()
	edit.layer = i
	edit.colour = int(colours.get(i, 1))
	_apply_mirror()
	_place_grid()
	_update_ghost()
	notify_changed()


func set_layer_visible(i: int, on: bool) -> void:
	if on:
		hidden.erase(i)
	else:
		hidden[i] = true
	if stage:
		stage.set_layer_visible(i, on)
	_sync_layers()
	notify_changed()


func set_layer_locked(i: int, on: bool) -> void:
	if on:
		edit.locked[i] = true
	else:
		edit.locked.erase(i)
	edit.cancel()
	_update_ghost()
	notify_changed()


## Solid cubes of the layer stop people (collide auto) or not (none).
func set_layer_collide(i: int, on: bool) -> void:
	_change_entry(i, func(e: Dictionary) -> void: e["collide"] = "auto" if on else "none")


## A new empty layer `name` with `voxel` metre cubes; "" or why not.
func add_layer(name: String, voxel: float) -> String:
	if source == null:
		return "no space open"
	name = clean_layer_name(name)
	if name == "":
		return tr("Use letters, digits, _ . + or - in a layer's name.")
	for l: Dictionary in layers():
		if l.name == name:
			return tr("There is already a layer called %s.") % name
	var lo := Vector3(-NEW_LAYER_HALF, 0.0, -NEW_LAYER_HALF)
	var hi := Vector3(NEW_LAYER_HALF, NEW_LAYER_UP, NEW_LAYER_HALF)
	var entry := {"name": name, "file": "voxels/%s.vox" % name, "voxel": voxel,
		"bounds": {"lo": [lo.x, lo.y, lo.z], "hi": [hi.x, hi.y, hi.z]}, "collide": "auto"}
	var e := source.world.add_layer(entry, PackedByteArray())
	if e != "":
		return e
	(source.doc["layers"] as Array).append(entry)
	source.note_doc()
	if stage:
		stage.queue_layer(source.world.layer_count() - 1)
	select_layer(source.world.layer_count() - 1)
	_after_structure()
	return ""


## Removes layer `i` and its cubes (undo can't bring it back: the view
## asks first when it has cubes).
func remove_layer(i: int) -> void:
	if source == null or i < 0 or i >= source.world.layer_count() or source.world.layer_count() <= 1:
		return
	edit.cancel()
	source.world.remove_layer(i)
	(source.doc["layers"] as Array).remove_at(i)
	if stage:
		stage.remove_layer(i)
	var shift := func(d: Dictionary) -> Dictionary:
		var out := {}
		for k: int in d:
			if k != i:
				out[k - 1 if k > i else k] = d[k]
		return out
	hidden = shift.call(hidden)
	edit.locked = shift.call(edit.locked)
	colours = shift.call(colours)
	edit.layer = clampi(edit.layer - (1 if edit.layer >= i and edit.layer > 0 else 0), 0, source.world.layer_count() - 1)
	source.note_doc()
	for k in source.world.layer_count():
		source.note_edit(k)  # files are written by index
	_after_structure()
	select_layer(edit.layer)


func _after_structure() -> void:
	saved = Saved.UNSAVED
	_checks_dirty = true
	_sync_layers()
	notify_changed()


## A layer name the kit accepts (letters, digits, _ . + -), or "".
static func clean_layer_name(name: String) -> String:
	var out := ""
	for ch in name.strip_edges().replace(" ", "_"):
		if (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9") or ch in "_.+-":
			out += ch
	return out.left(LAYER_NAME_MAX)


func _change_entry(i: int, change: Callable) -> void:
	if source == null or i < 0 or i >= source.world.layer_count():
		return
	var e: Dictionary = source.doc.layers[i]
	change.call(e)
	var err := source.world.set_layer_entry(i, e)
	if err != "":
		push_warning("creator: layer %d: %s" % [i, err])
		return
	source.note_doc()
	if stage:
		stage.queue_layer(i)
	_after_structure()


func _sync_layers() -> void:
	var vis := PackedInt32Array()
	if source:
		for i in source.world.layer_count():
			if not hidden.has(i):
				vis.append(i)
	edit.visible_layers = vis


# --- colours -------------------------------------------------------------

## The current layer's colours (sRGB), as many as the bar offers.
func palette() -> PackedColorArray:
	if source == null:
		return PackedColorArray()
	var p := source.world.get_palette(edit.layer)
	return p.slice(0, CreatorPalette.shown_count(p, source.world.colour_counts(edit.layer)))


func colour() -> int:
	return edit.colour


func set_colour(c: int) -> void:
	if c < 1 or c > CreatorPalette.MAX_COLOURS:
		return
	edit.colour = c
	colours[edit.layer] = c
	picking = false
	if edit.erase:
		edit.erase = false
	notify_changed()


## Colour `c` of the current layer becomes `srgb`.
func edit_colour(c: int, srgb: Color) -> void:
	if source == null or c < 1 or c > CreatorPalette.MAX_COLOURS:
		return
	source.world.set_colour(edit.layer, c, Color(srgb, 1.0))
	source.note_edit(edit.layer)  # the palette lives in the layer's file; the world marks its bricks
	saved = Saved.UNSAVED
	notify_changed()


func colour_kind(c: int) -> CreatorPalette.Kind:
	if source == null:
		return CreatorPalette.Kind.SOLID
	return CreatorPalette.kind_of(source.doc.layers[edit.layer], c)


func set_colour_kind(c: int, kind: CreatorPalette.Kind) -> void:
	if source == null or CreatorPalette.kind_of(source.doc.layers[edit.layer], c) == kind:
		return
	_change_entry(edit.layer, func(e: Dictionary) -> void: CreatorPalette.set_kind(e, c, kind))


## Cubes of colour `c` in the current layer.
func colour_cubes(c: int) -> int:
	if source == null or c < 1 or c > CreatorPalette.MAX_COLOURS:
		return 0
	return source.world.colour_counts(edit.layer)[c]


# --- title, texts --------------------------------------------------------

func rename(new_title: String) -> void:
	var t := CreatorProjects.clean_title(new_title)
	if t == "" or source == null or t == title:
		return
	title = t
	var manifest: Dictionary = source.doc.get("manifest", {})
	manifest["title"] = t
	source.doc["manifest"] = manifest
	source.note_doc()
	projects.rename(project_id, t)
	saved = Saved.UNSAVED
	notify_changed()


func saved_text() -> String:
	match saved:
		Saved.SAVING:
			return tr("Saving…")
		Saved.UNSAVED:
			return tr("Not saved yet")
		Saved.FAILED:
			return tr("Couldn't save")
	return tr("Saved on this device")


## "61k of 160k triangles".
func budget_text(short := false) -> String:
	if short:
		return compact(triangles)
	return tr("%s of %s triangles") % [compact(triangles), compact(budget)]


## 0..1+ of the budget used.
func budget_used() -> float:
	return float(triangles) / float(maxi(budget, 1))


static func compact(n: int) -> String:
	if n >= 10000:
		return "%dk" % roundi(n / 1000.0)
	if n >= 1000:
		return "%.1fk" % (n / 1000.0)
	return str(n)


## The line under the world saying what the tool does now.
func hint(touch: bool) -> String:
	if picking:
		return tr("Tap a cube to take its colour")
	if not edit.pending.is_empty():
		var s := edit.shape_size()
		return tr("Box: %d × %d × %d cubes · drag the round handles · tap Place") % [s.x, s.z, s.y]
	if edit.locked.has(edit.layer):
		return tr("This layer is locked")
	if tool == Tool.PAINT:
		return tr("Tap a cube to recolour every cube of its colour") if edit.paint == CreatorEdit.Paint.REPLACE \
			else (tr("Tap or drag over cubes to paint them") if touch else tr("Click or drag over cubes to paint them"))
	var hold := tr("hold, then drag") if touch else tr("drag")
	match edit.shape:
		CreatorEdit.Shape.BOX:
			return tr("Box: %s corner to corner") % hold
		CreatorEdit.Shape.LINE:
			return tr("Line: %s from end to end") % hold
		CreatorEdit.Shape.SPHERE:
			return tr("Sphere: %s out from the middle") % hold
		CreatorEdit.Shape.FILL:
			return tr("Fill: tap a flat area") if touch else tr("Fill: click a flat area")
		CreatorEdit.Shape.EXTRUDE:
			return tr("Extrude: %s a face out or in") % hold
	if edit.erase:
		return tr("Tap to remove · %s to remove more") % hold if touch else tr("Click to remove · drag to remove more")
	return tr("Tap to place · %s to paint · drag to turn") % hold if touch else \
		tr("Click to place · drag to paint · right-click removes")


# --- editor state in voxspace.json -----------------------------------------

func _remember_editor() -> void:
	if source == null or cam == null:
		return
	var ed: Dictionary = (source.doc.get("editor", {}) as Dictionary).duplicate() if source.doc.get("editor") is Dictionary else {}
	var now := {"camera": {"focus": [snappedf(cam.focus.x, 0.01), snappedf(cam.focus.y, 0.01), snappedf(cam.focus.z, 0.01)],
		"yaw": snappedf(rad_to_deg(cam.yaw), 0.1), "pitch": snappedf(rad_to_deg(cam.pitch), 0.1),
		"distance": snappedf(cam.distance, 0.01)}, "grid": plane_height, "layer": edit.layer}
	var changed := false
	for k: String in now:
		if str(ed.get(k)) != str(now[k]):
			ed[k] = now[k]
			changed = true
	if changed:
		source.doc["editor"] = ed
		source.note_doc()


func _restore_editor() -> void:
	var ed: Dictionary = source.doc.get("editor", {}) if source.doc.get("editor") is Dictionary else {}
	edit.layer = clampi(int(ed.get("layer", 0)), 0, maxi(source.world.layer_count() - 1, 0))
	edit.colour = 1
	plane_height = float(ed.get("grid", 0.0))
	var c: Variant = ed.get("camera")
	if cam and c is Dictionary and (c as Dictionary).get("focus") is Array:
		var f: Array = c.focus
		cam.focus = Vector3(float(f[0]), float(f[1]), float(f[2]))
		cam.yaw = deg_to_rad(float(c.get("yaw", 45.0)))
		cam.pitch = clampf(deg_to_rad(float(c.get("pitch", -35.0))), CreatorCamera.MIN_PITCH, CreatorCamera.MAX_PITCH)
		cam.distance = clampf(float(c.get("distance", 30.0)), CreatorCamera.MIN_DISTANCE, CreatorCamera.MAX_DISTANCE)
		cam.apply()
	elif cam:
		frame_all()
	_place_grid()
