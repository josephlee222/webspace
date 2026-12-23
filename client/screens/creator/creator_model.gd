class_name CreatorModel
extends ScreenModel
## The editor's data and actions (docs/creating.md), in parts:
##
## - `project` (CreatorProject): the open project's source, saving, checks.
## - `layers` (CreatorLayers): its layers and their colours.
## - `tools` (CreatorTools): the tool, the pointer, pieces, stamps, undo.
## - `yours` (CreatorYours): the template's "Make it yours" list.
## - `publisher` (CreatorPublisher): Test on server and Publish.
##
## This opens and closes them together and moves the camera. The 3D parts
## (CreatorStage, CreatorCamera) are made by AppCreator, which owns where
## they sit in the scene; tests give their own.

## Leave the editor (Back, or the project couldn't open).
signal ended
## Walk here: drop the avatar at `at` facing `yaw` (AppCreator does it).
signal walk_requested(at: Vector3, yaw: float)
## Back to editing from Walk here.
signal walk_end_requested

var edit := CreatorEdit.new()
var project := CreatorProject.new()
var layers := CreatorLayers.new(project, edit)
var tools := CreatorTools.new(project, layers, edit)
## The template's "Make it yours" list.
var yours := CreatorYours.new(project, tools)
## AppCreator gives it.
var publisher: CreatorPublisher
var stage: CreatorStage:
	set(v):
		stage = v
		layers.stage = v
		tools.stage = v
var cam: CreatorCamera:
	set(v):
		cam = v
		tools.cam = v
## Walking the space (AppCreator sets it).
var walking := false
var look_rev := 0  ## Up by one on each sky or weather change (CreatorLook).


func _init() -> void:
	project.opened.connect(_on_opened)
	for part: RefCounted in [project, layers, tools, yours]:
		part.connect(&"changed", notify_changed)
	project.changed.connect(yours.check)
	tools.changed.connect(yours.check)


## Opens project `id`; it is ready after a few tick()s.
func open(id: String) -> void:
	close()
	project.open(id)


## Saves and lets go.
func close() -> void:
	if is_ready() and cam:
		CreatorHints.remember_view(project.source, cam, tools.plane_height, layers.current())
	project.close()
	if stage:
		stage.clear()
		stage.ghost.hide_all()
	yours.clear()
	tools.clear()
	edit.world = null


func is_ready() -> bool:
	return project.state == CreatorProject.State.READY


## Each frame (the screen calls it).
func tick(delta: float) -> void:
	project.tick(delta, stage)


func _on_opened() -> void:
	edit.world = project.source.world
	if stage:
		stage.show_world(edit.world)
		edit.grid = stage.grid
		if cam:
			stage.camera = cam.camera
	_restore_view()
	layers.reset()
	tools.reset()
	yours.reset()


## The camera, grid height and layer the project was left with
## (CreatorHints.remember_view).
func _restore_view() -> void:
	var ed: Dictionary = project.source.doc.get("editor", {}) if project.source.doc.get("editor") is Dictionary else {}
	edit.layer = clampi(int(ed.get("layer", 0)), 0, maxi(layers.count() - 1, 0))
	edit.colour = 1
	tools.plane_height = float(ed.get("grid", 0.0))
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
	tools.place_grid()


# --- camera --------------------------------------------------------------

func turn(px: Vector2) -> void:
	if cam:
		cam.turn(px / maxf(Ui.dp(1.0), 0.01))
		tools.update_ghost()


func zoom(steps: float, at := Vector2(-1, -1)) -> void:
	if cam == null:
		return
	var toward: Variant = null
	if at.x >= 0.0 and project.source:
		var r := cam.ray(at)
		var h: Dictionary = project.source.world.pick(edit.visible_layers, r[0], r[1], CreatorEdit.REACH_M)
		if h.get("hit", false):
			toward = r[0] + r[1] * float(h.distance)
	cam.zoom(steps, toward)
	tools.place_grid()


func pan(px: Vector2, view_height: float) -> void:
	if cam:
		cam.pan(px, view_height)
		tools.place_grid()


## Flies the camera (WASD QE, a stick).
func fly(move: Vector3, delta: float) -> void:
	if cam and move != Vector3.ZERO:
		cam.fly(move, delta)
		tools.place_grid()


## Frames the whole space (F, or a double tap with nothing there).
func frame_all() -> void:
	var box: Variant = CreatorChecks.space_box(project.source.world) if project.source else null
	if cam and box != null:
		cam.frame(box)
		tools.place_grid()


## Show me: frames a problem's place.
func show_problem(i: int) -> void:
	if i < 0 or i >= project.problems.size() or cam == null:
		return
	var where: Variant = project.problems[i].where
	if where is AABB:
		cam.frame(where)
		tools.place_grid()
		if stage:
			stage.ghost.show_box(where, CreatorGhost.Kind.SELECT)


## Walk here: the ground under the camera's focus, else the first spawn.
func walk_here() -> void:
	if project.source == null:
		return
	project.save()
	var spawns := tools.pieces.spawn_points()
	var at: Vector3 = spawns[0].position if not spawns.is_empty() else Vector3.ZERO
	if cam:
		var top := cam.focus + Vector3.UP * 60.0
		var h: Dictionary = project.source.world.pick(edit.visible_layers, top, Vector3.DOWN, 200.0)
		at = top + Vector3.DOWN * float(h.distance) if h.get("hit", false) else at
	walk_requested.emit(at, cam.yaw if cam else 0.0)


func stop_walking() -> void:
	if walking:
		walk_end_requested.emit()


## Frames the selected piece (Show me in the inspector).
func frame_piece() -> void:
	if cam and tools.piece_tool.selected != "":
		cam.frame(tools.pieces.box_of(tools.piece_tool.selected).grow(2.0))
		tools.place_grid()
