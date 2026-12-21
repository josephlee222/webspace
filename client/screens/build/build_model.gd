class_name BuildModel
extends ScreenModel
## The build view's data and actions (0.4.0 M20-D, docs/building.md): one
## canvas, the tool, the colour, mirror, undo and redo, and turning the
## orbit camera. It wraps SpaceCanvases (picking, sending edits, the
## cursor), the avatar's CameraRig (orbit mode) and its MoveInput (no
## walking while building); AppBuild attaches them.
##
## Edits: a tap sends at once; a painted line collects the blocks it
## crosses and sends them every FLUSH_S or MAX_BATCH blocks, so a drag is
## a few messages, not one per block. Each block shows at once (the room's
## answer replaces the guess, SpaceCanvases), and each send ticks the
## phone's vibration (Haptics.tick).

## The view's leave: the canvas went away, or this visitor may no longer build.
signal ended
## Blocks went to the room: placed, or (`erased`) all taken off (the clicks).
signal sent(erased: bool)
## A short note for the person (a toast): a copy saved, or why not.
signal note(text: String)

enum Tool { PLACE, ERASE, PICK }

## Seconds between sends while a line is painted, and the most blocks in one.
const FLUSH_S := 0.1
const MAX_BATCH := 64
## Turning: radians for each dp a finger or the mouse moves.
const TURN_PER_DP := 0.008
## Keys and sticks turn this many radians a second.
const KEY_TURN_SPEED := 1.8

## The canvas built on ("" when closed), its title and palette.
var canvas := ""
var title := ""
var palette := PackedColorArray()
## The colour placed: 1-based into the palette.
var colour := 1
var tool := Tool.PLACE
## Every edit is mirrored across the canvas's width (x) too.
var mirror := false
var history := BuildHistory.new()
## Saves a .vox: func(file_name, bytes) -> {ok, cancelled}, awaited. Tests
## swap it; by default the OS's save picker (FilePicker).
var saver: Callable
## The person's stamps in Create (made when first used; tests set one).
var stamps: CreatorStamps

## Set by AppBuild (tests give stand-ins).
var canvases: SpaceCanvases
var rig: CameraRig
var input: MoveInput

var _line := {}  # the line being painted: {axis, plane, layer, last: Vector3i}
var _batch_cells: Array[Vector3i] = []
var _batch_colours := PackedByteArray()
var _since_flush := 0.0


func attach(space_canvases: SpaceCanvases, camera_rig: CameraRig, move_input: MoveInput) -> void:
	canvases = space_canvases
	rig = camera_rig
	input = move_input
	canvases.canvas_changed.connect(_on_canvas_changed)


## Starts building on `name`; false when this visitor can't build there.
func open(name: String) -> bool:
	var v := canvases.buildable(name) if canvases else null
	if v == null:
		return false
	canvas = name
	var d: Dictionary = canvases.def.canvases[name]
	palette = d.palette
	colour = clampi(colour, 1, maxi(palette.size(), 1))
	title = v.label_text if v.label_text != "" else tr("Build")
	tool = Tool.PLACE
	mirror = false
	history.clear()
	_line.clear()
	var box := v.world_box()
	if rig:
		rig.orbit(box.get_center(), box.size.length() * 0.5)
	if input:
		input.suspended = true
	notify_changed()
	return true


## Back to walking (the view closed).
func close() -> void:
	if canvas == "":
		return
	end_line()
	_send_batch()
	canvases.hide_cursor()
	canvas = ""
	if rig:
		rig.follow_avatar()
	if input:
		input.suspended = false
	notify_changed()


func is_open() -> bool:
	return canvas != ""


func set_tool(t: Tool) -> void:
	tool = t
	notify_changed()


func toggle_mirror() -> void:
	mirror = not mirror
	notify_changed()


## Picks palette colour `c` (1-based) and the Place tool.
func set_colour(c: int) -> void:
	if c < 1 or c > palette.size():
		return
	colour = c
	if tool != Tool.PLACE:
		tool = Tool.PLACE
	notify_changed()


## The next (or previous, -1) colour, wrapping round.
func step_colour(by: int) -> void:
	if palette.is_empty():
		return
	set_colour(posmod(colour - 1 + by, palette.size()) + 1)


## True when the canvas has blocks to keep a copy of.
func can_keep() -> bool:
	var v: CanvasView = canvases.views.get(canvas) if canvases else null
	return v != null and v.canvas.count() > 0


## Keeps a copy of the build as a .vox file where the person picks.
func save_vox() -> void:
	var v: CanvasView = canvases.views.get(canvas) if canvases else null
	if v == null or v.canvas.count() == 0:
		note.emit(tr("Place some blocks first"))
		return
	var name := BuildKeep.file_name(title)
	var bytes := BuildKeep.vox_bytes(v)
	var saved: Dictionary
	if saver.is_valid():
		saved = await saver.call(name, bytes)
	else:
		saved = await FilePicker.new().save(tr("Save your build"), name, PackedStringArray([BuildKeep.EXTENSION]), bytes)
	if saved.get("ok", false):
		var shown := String(saved.get("path", "")).get_file()  # Android gives a content URI
		note.emit(tr("Saved %s") % (shown if shown.ends_with("." + BuildKeep.EXTENSION) else name))
	elif not saved.get("cancelled", false):
		note.emit(tr("Couldn't save the file"))


## Keeps a copy of the build as one of the person's stamps in Create.
func add_to_stamps() -> void:
	var v: CanvasView = canvases.views.get(canvas) if canvases else null
	if v == null or v.canvas.count() == 0:
		note.emit(tr("Place some blocks first"))
		return
	if stamps == null:
		stamps = CreatorStamps.new()
	if BuildKeep.to_stamps(v, title, stamps) != "":
		note.emit(tr("Added to your stamps in Create"))
	else:
		note.emit(tr("Couldn't add it to your stamps"))


func can_undo() -> bool:
	return history.can_undo()


func can_redo() -> bool:
	return history.can_redo()


func undo() -> void:
	_replay(history.undo())


func redo() -> void:
	_replay(history.redo())


## A tap or click at `at` (viewport pixels) with the current tool.
func tap(at: Vector2) -> void:
	match tool:
		Tool.PLACE:
			place_at(at)
		Tool.ERASE:
			erase_at(at)
		Tool.PICK:
			pick_at(at)


func place_at(at: Vector2) -> void:
	var hit := _pick(at)
	if hit.get("hit", false) and hit.place_inside:
		_edit([hit.place as Vector3i], colour)
		_send_batch()


func erase_at(at: Vector2) -> void:
	var hit := _pick(at)
	if hit.get("hit", false) and not hit.floor:
		_edit([hit.cell as Vector3i], 0)
		_send_batch()


## Takes the colour of the block at `at`, then places with it.
func pick_at(at: Vector2) -> void:
	var hit := _pick(at)
	if not hit.get("hit", false) or hit.floor:
		return
	var c: int = canvases.views[canvas].canvas.get_cell(hit.cell)
	if c > 0:
		set_colour(c)


## Shows where a tap at `at` would act (the mouse or a gamepad's cursor);
## off the canvas, no cursor.
func hover(at: Vector2) -> void:
	var hit := _pick(at)
	if tool == Tool.PICK or not hit.get("hit", false):
		canvases.hide_cursor()
	elif tool == Tool.ERASE:
		if hit.floor:
			canvases.hide_cursor()
		else:
			canvases.show_cursor(canvas, hit.cell, colour, true)
	elif hit.place_inside:
		canvases.show_cursor(canvas, hit.place, colour, false)
	else:
		canvases.hide_cursor()


func hide_cursor() -> void:
	if canvases:
		canvases.hide_cursor()


## A line starts at `at`: it paints (or erases) along the face it starts
## on, one undo step for the whole line.
func begin_line(at: Vector2) -> void:
	end_line()
	var hit := _pick(at)
	if not hit.get("hit", false) or tool == Tool.PICK or (tool == Tool.ERASE and hit.floor):
		return
	var n: Vector3i = hit.normal
	var axis := 0 if n.x != 0 else (1 if n.y != 0 else 2)
	var cell: Vector3i = hit.cell
	var target: Vector3i = hit.place if tool == Tool.PLACE else cell
	_line = {axis = axis, plane = float(cell[axis] + (1 if n[axis] > 0 else 0)), layer = target[axis], last = target}
	history.begin_line()
	if tool == Tool.PLACE and not hit.place_inside:
		return
	_edit([target], colour if tool == Tool.PLACE else 0)


## The line goes on to `at`: every cell between the last one and this
## one, on the line's layer, so a fast drag leaves no gaps.
func line_to(at: Vector2) -> void:
	if _line.is_empty():
		return
	var cam := rig.camera if rig else null
	if cam == null:
		return
	var p: Variant = canvases.on_plane(canvas, cam.project_ray_origin(at), cam.project_ray_normal(at), _line.axis, _line.plane)
	if p == null:
		return
	var cell := Vector3i((p as Vector3).floor())
	cell[_line.axis] = _line.layer
	var cells: Array[Vector3i] = []
	for c in _between(_line.last, cell):
		cells.append(c)
	_line.last = cell
	_edit(cells, colour if tool == Tool.PLACE else 0)


func end_line() -> void:
	if _line.is_empty():
		return
	_line.clear()
	_send_batch()
	history.end_line()


## Turns the camera by `pixels` of a drag (the same turn at any UI size).
func turn(pixels: Vector2) -> void:
	if rig:
		rig.turn(pixels / maxf(Ui.dp(1.0), 0.01) * TURN_PER_DP)


## Keys or a stick: `dir` (-1..1 each way) for `delta` seconds.
func turn_by_keys(dir: Vector2, delta: float) -> void:
	if rig and dir != Vector2.ZERO:
		rig.turn(dir * KEY_TURN_SPEED * delta)


func zoom(steps: float) -> void:
	if rig:
		rig.zoom(steps)


## Pans by `pixels` of a two-finger move in a view `height` pixels tall.
func pan(pixels: Vector2, height: float) -> void:
	if rig == null or rig.camera == null or height <= 0.0:
		return
	var per_px := 2.0 * rig.distance * tan(deg_to_rad(rig.camera.fov) * 0.5) / height
	rig.pan(Vector2(-pixels.x, pixels.y) * per_px)


## Once a frame while open: a painted line sends what it collected.
func process(delta: float) -> void:
	_since_flush += delta
	if _since_flush >= FLUSH_S:
		_send_batch()


## The colours as the view shows them: [Color, ...] in palette order.
func colours() -> PackedColorArray:
	return palette


func _pick(at: Vector2) -> Dictionary:
	var cam := rig.camera if rig else null
	if canvas == "" or cam == null:
		return {hit = false}
	return canvases.pick(canvas, cam.project_ray_origin(at), cam.project_ray_normal(at))


## Collects `cells` set to colour `c` (and their mirror images) for the
## next send, remembering what they were for undo.
func _edit(cells: Array[Vector3i], c: int) -> void:
	var v: CanvasView = canvases.views.get(canvas)
	if v == null:
		return
	var size: Vector3i = v.def.size
	var all: Array[Vector3i] = []
	for cell in cells:
		all.append(cell)
		if mirror:
			var m := Vector3i(size.x - 1 - cell.x, cell.y, cell.z)
			if m != cell:
				all.append(m)
	var changed: Array[Vector3i] = []
	var before := PackedByteArray()
	var after := PackedByteArray()
	for cell in all:
		if v.index_of(cell) < 0 or cell in _batch_cells:
			continue
		var was: int = v.canvas.get_cell(cell)
		if was == c:
			continue
		changed.append(cell)
		before.append(was)
		after.append(c)
	if changed.is_empty():
		return
	history.record(changed, before, after)
	_batch_cells.append_array(changed)
	_batch_colours.append_array(after)
	if _batch_cells.size() >= MAX_BATCH:
		_send_batch()


func _send_batch() -> void:
	_since_flush = 0.0
	if _batch_cells.is_empty():
		return
	var cells := _batch_cells
	var cols := _batch_colours
	_batch_cells = []
	_batch_colours = PackedByteArray()
	if canvases.build(canvas, cells, cols):
		Haptics.tick()
		sent.emit(_all_zero(cols))
	notify_changed()


func _replay(step: Dictionary) -> void:
	if step.is_empty() or canvas == "":
		return
	_send_batch()
	if canvases.build(canvas, step.cells, step.colours):
		Haptics.tick()
		sent.emit(_all_zero(step.colours))
	notify_changed()


static func _all_zero(colours: PackedByteArray) -> bool:
	for c in colours:
		if c != 0:
			return false
	return true


## The cells on a straight line from `a` to `b` (one layer), after `a`.
static func _between(a: Vector3i, b: Vector3i) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	var d := b - a
	var steps := maxi(maxi(absi(d.x), absi(d.y)), absi(d.z))
	for i in range(1, steps + 1):
		var t := float(i) / float(steps)
		out.append(Vector3i((Vector3(a) + Vector3(d) * t).round()))
	return out


## The room changed what this visitor may do: the view leaves when the
## canvas is gone or no longer theirs to build on.
func _on_canvas_changed(n: String) -> void:
	if n == canvas and canvases.buildable(n) == null:
		ended.emit()
