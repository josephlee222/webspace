extends RefCounted
## The work of shots.gd, loaded at run time: the app's classes use its
## autoloads, which a `-s` script cannot name when it is compiled.

const SETTLE_FRAMES := 12

var root: Window
var _out := ""
## Where to write the space's thumbnail (first view), or "": a .webp is
## saved lossy, and arg "thumb_size=800x450" asks for another size.
var _thumb := ""
var _thumb_size := THUMB
## Hours of the day to render a skybox space at (arg "hours=13,18.5,0");
## empty = the space's own sky only.
var _hours: Array[float] = []
## Views to render again with the built-in avatars standing in front of the
## camera (arg "people=lobby,fountain"): <view>-people near, <view>-people-far
## at mid distance with their far copies.
var _people: PackedStringArray = []
var _look: SpaceEnvironment
var _lights: SpaceLights
var _streamer: ChunkStreamer
var _tree: SceneTree

## A space's thumbnail size (the app's Places.THUMB_SIZE).
const THUMB := Vector2i(320, 180)


func start(tree: SceneTree, args: PackedStringArray) -> void:
	_tree = tree
	root = tree.root
	_out = args[2]
	DirAccess.make_dir_recursive_absolute(_out)
	root.size = Vector2i(int(args[3]), int(args[4]))
	for a in args.slice(5):
		if a.begins_with("hours="):
			for h in a.trim_prefix("hours=").split(",", false):
				_hours.append(clampf(float(h), 0.0, 24.0))
		elif a.begins_with("night="):
			NightFloor.renderer = a.trim_prefix("night=")  # nights as bright as this renderer's
		elif a.begins_with("thumb_size="):
			var wh := a.trim_prefix("thumb_size=").split("x")
			_thumb_size = Vector2i(int(wh[0]), int(wh[1]))
		elif a.begins_with("people="):
			_people = a.trim_prefix("people=").split(",", false)
		else:
			_thumb = a
	await _run(args[0], args[1])


func _run(views_path: String, folder: String) -> void:
	var views: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(views_path))
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("space.json")))
	# The app's own sky and sun, as every space starts from them.
	var app: Node = load("res://app/app.tscn").instantiate()
	var world_env: WorldEnvironment = app.get_node("WorldEnvironment")
	var sun: DirectionalLight3D = app.get_node("Sun")
	for n: Node in [world_env, sun]:
		app.remove_child(n)
		root.add_child(n)
	app.free()
	var look := SpaceEnvironment.new()
	_look = look
	root.add_child(look)
	look.attach(world_env, sun)
	# A timed sky shows its own hour (time.hour), not the hour of the run.
	look.clock = func() -> float: return 0.0
	var env: Dictionary = manifest.get("environment", {})
	var sky_url := String(env.get("sky", ""))
	look.apply({"look": env, "sky": sky_url})
	if not env.has("skybox"):
		_hours.clear()
	if sky_url != "":
		var shown := [false]
		look.sky_image_shown.connect(func(_url: String) -> void: shown[0] = true)
		look.show_sky_image(sky_url, folder.path_join(sky_url))
		for i in 600:  # a few seconds at most; an unreadable sky is skipped
			if shown[0]:
				break
			await _tree.process_frame

	var result: SpaceLoader.Result = await SpaceLoader.new().load_glb(folder.path_join("scene.glb"))
	if not result.ok():
		push_error("shots.gd: %s" % result.message)
		_tree.quit(1)
		return
	root.add_child(result.root)
	root.msaa_3d = Viewport.MSAA_4X
	_lights = SpaceLights.new()
	root.add_child(_lights)
	_lights.environment = look
	look.darkness_changed.connect(_lights.set_darkness)
	_lights.set_darkness(look.darkness)
	_lights.add(result.root)
	for node in result.root.find_children("*", "Area3D", true, false):
		if node is Portal:
			PortalLook.dress(node, QualityManager.Tier.HIGH, false)  # styled portals
	await _show_logic(folder, manifest, result.root)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.current = true
	camera.far = 1000.0
	_stream(manifest, folder, result.root, camera)

	var stats := {}
	var space := String(views.get("space", folder.get_file()))
	if _hours.is_empty():
		await _views(views, space, camera, "", stats)
	for h in _hours:
		# The space's sky at that hour, as a timed skybox shows it.
		var timed := env.duplicate(true)
		timed.skybox["time"] = {"hour": h}
		look.apply({"look": timed, "sky": sky_url})
		await _views(views, space, camera, "-h%s" % String.num(h, 1).replace(".", "_"), stats)
	for v: Dictionary in views.get("views", []):
		if String(v.name) in _people:
			await _people_views(v, space, camera, stats)
	var f := FileAccess.open(_out.path_join("%s-stats.json" % space), FileAccess.WRITE)
	f.store_string(JSON.stringify(stats, "  ") + "\n")
	f.close()
	_tree.quit(0)


## The space's logic as logic.json starts it, without a room: panes (bindings
## are empty), prop sets with their starting models and labels, NPCs standing
## where they start, their models read from the folder, and build canvases with
## their starting blocks.
func _show_logic(folder: String, manifest: Dictionary, scene: Node3D) -> void:
	var logic_file := String(manifest.get("logic", ""))
	if logic_file == "":
		return
	var def := LogicDef.parse(FileAccess.get_file_as_string(folder.path_join(logic_file)))
	if def == null:
		return
	var logic := SpaceLogic.new()
	root.add_child(logic)
	# Files of the space stand in for the asset cache.
	var file := func(url: String, _sha: String, _size: int, _prio: int, _origins: Array, _max: int) -> Dictionary:
		return {ok = FileAccess.file_exists(url), path = url, pin = url.sha256_text()}
	var in_folder := func(ref: String) -> String: return folder.path_join(ref)
	logic.sets.root = scene
	logic.sets.fetch = file
	logic.sets.resolve = in_folder
	logic.npcs.root = scene
	logic.npcs.fetch = file
	logic.npcs.resolve = in_folder
	logic.npcs.clock = func() -> float: return 0.0
	logic.canvases.root = scene
	logic.canvases.fetch = file
	logic.canvases.resolve = in_folder
	logic.use(def)
	for i in 900:  # models load in the background; give them 15 s at most
		if not logic.sets.loading() and not logic.npcs.loading() and not logic.canvases.busy():
			break
		await _tree.process_frame
	if def.panes.is_empty():
		return
	var panes := SpacePanes.new()
	root.add_child(panes)
	panes.logic = logic
	var models := {}
	for pane: String in def.panes:
		var bytes := FileAccess.get_file_as_bytes(folder.path_join(def.panes[pane].document))
		var r := SpacePanes.parse_document(bytes)
		var m := PaneModel.make(pane, logic)
		m.set_document(r.get("document", {}) if r.get("ok", false) else {}, String(r.get("message", "")))
		models[pane] = m
		panes.put_document(pane, m.document, m.problem)
	panes.surface_added.connect(func(s: PaneSurface) -> void:
		var m: PaneModel = models[s.pane]
		s.set_content(PaneDocumentView.make(m))
		s.visible = m.is_visible())
	panes.add(scene)


## A space with chunks (districts) streams them round the camera as the app
## does, so each view shows what a visitor standing there sees: the app's own
## ChunkStreamer, reading the space's folder.
func _stream(manifest: Dictionary, folder: String, scene: Node3D, camera: Camera3D) -> void:
	var chunks := []
	for c: Dictionary in manifest.get("chunks", []):
		var entry := {
			"id": c.id, "url": folder.path_join(c.url),
			"min": Vector3(c.bounds[0][0], c.bounds[0][1], c.bounds[0][2]),
			"max": Vector3(c.bounds[1][0], c.bounds[1][1], c.bounds[1][2]),
		}
		for key in ["load", "free", "covers"]:
			if c.has(key):
				entry[key] = c[key]
		chunks.append(entry)
	if chunks.is_empty():
		return
	_streamer = ChunkStreamer.new()
	_streamer.parent = scene
	_streamer.viewer = camera
	_streamer.fetch = func(c: Dictionary) -> Dictionary: return {"ok": true, "path": c.url, "pin": c.id}
	_streamer.chunk_loaded.connect(func(_id: String, chunk: Node3D) -> void:
		_lights.add(chunk)
		_look.weather.apply_to_scene(chunk))
	root.add_child(_streamer)
	_streamer.setup(chunks)


## Lets the streamer load everything the view wants (and free the rest).
func _settle_chunks() -> void:
	if _streamer == null:
		return
	for i in 3000:  # big districts take a while; a minute at most
		_streamer.update_now()
		await _tree.process_frame
		if _streamer.in_flight() == 0 and i > 2:
			_streamer.update_now()
			if _streamer.in_flight() == 0:
				return


func _views(views: Dictionary, space: String, camera: Camera3D, suffix: String, stats: Dictionary) -> void:
	for v: Dictionary in views.get("views", []):
		var eye := Vector3(v.eye[0], v.eye[1], v.eye[2])
		var target := Vector3(v.target[0], v.target[1], v.target[2])
		camera.fov = float(v.get("fov", 60.0))
		camera.look_at_from_position(eye, target)
		await _settle_chunks()
		_lights._pick()  # the lamps near this view
		for i in SETTLE_FRAMES:
			await _tree.process_frame
		await RenderingServer.frame_post_draw
		var name := "%s-%s%s.png" % [space, v.name, suffix]
		var img := root.get_texture().get_image()
		img.save_png(_out.path_join(name))
		if _thumb != "" and stats.is_empty():
			# The first view, shrunk in steps (sharper than one big step).
			while img.get_width() >= _thumb_size.x * 2:
				img.resize(img.get_width() / 2, img.get_height() / 2, Image.INTERPOLATE_CUBIC)
			img.resize(_thumb_size.x, _thumb_size.y, Image.INTERPOLATE_CUBIC)
			if _thumb.get_extension() == "webp":
				img.save_webp(_thumb, true, 0.85)
			else:
				img.save_png(_thumb)
			print("shots: thumbnail %s" % _thumb)
		var key: String = v.name + suffix
		stats[key] = {
			"triangles": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
			"draw_calls": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		}
		print("shots: %s  %d triangles, %d draw calls" % [name, stats[key].triangles, stats[key].draw_calls])


## Where people stand in a row facing the camera of the view: NEAR_M and
## FAR_M metres ahead of it. The far row shows the far copies, which the
## app swaps in from 30 m (RemoteAvatar Lod.MID), closer so a reviewer can
## judge them.
const PEOPLE_NEAR_M := 3.5
const PEOPLE_FAR_M := 14.0
const PEOPLE_GAP_M := 0.9


## The view again with each built-in avatar standing on the floor in
## front of the camera: once near, once far with the far copies showing
## (what other players see in a crowd).
func _people_views(v: Dictionary, space: String, camera: Camera3D, stats: Dictionary) -> void:
	var eye := Vector3(v.eye[0], v.eye[1], v.eye[2])
	var ahead := Vector3(v.target[0], v.target[1], v.target[2]) - eye
	ahead.y = 0.0
	if ahead.length() < 0.01:
		push_warning("shots.gd: view %s looks straight down; no people" % v.name)
		return
	ahead = ahead.normalized()
	var side := ahead.cross(Vector3.UP)
	var names: Array = AvatarCatalog.names()
	for far in [false, true]:
		var mid := eye + ahead * (PEOPLE_FAR_M if far else PEOPLE_NEAR_M)
		var gap := PEOPLE_GAP_M * (2.0 if far else 1.0)
		var bodies: Array[Node3D] = []
		for i in names.size():
			var scene := AvatarCatalog.scene(names[i])
			if scene == null:
				push_error("shots.gd: avatar %s is missing (python tools/build.py assets)" % names[i])
				continue
			var body := scene.instantiate() as Node3D
			root.add_child(body)
			var at := mid + side * (i - (names.size() - 1) / 2.0) * gap
			at.y = await _floor_below(at, eye.y)
			body.look_at_from_position(at, Vector3(eye.x, at.y, eye.z))
			_hold_idle(body)
			if far:
				var far_mesh := RemoteAvatar.far_copy_of(body)
				for m: Node in body.find_children("*", "MeshInstance3D", true, false):
					(m as MeshInstance3D).visible = m == far_mesh
			bodies.append(body)
		var view := v.duplicate()
		view.name = "%s-people%s" % [v.name, "-far" if far else ""]
		await _views({"views": [view]}, space, camera, "", stats)
		for body in bodies:
			body.queue_free()
		await _tree.process_frame


## The height of the first floor under `at`, searched from above the eye,
## or the eye's height less 1.7 m when nothing is hit.
func _floor_below(at: Vector3, eye_y: float) -> float:
	await _tree.physics_frame
	var from := Vector3(at.x, eye_y + 2.0, at.z)
	var ray := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 50.0)
	var hit := root.world_3d.direct_space_state.intersect_ray(ray)
	return float(hit.position.y) if hit else eye_y - 1.7


## Stands the avatar in its idle pose (first frame), as portraits do.
func _hold_idle(body: Node) -> void:
	var player := body.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if player == null or not player.has_animation("idle"):
		return
	player.play("idle")
	player.seek(0.0, true)
	player.pause()
