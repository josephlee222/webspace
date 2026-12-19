extends RefCounted
## The work of shots.gd, loaded at run time: the app's classes use its
## autoloads, which a `-s` script cannot name when it is compiled.

const SETTLE_FRAMES := 12

var root: Window
var _out := ""
## Where to write the space's thumbnail (first view, THUMB size), or "".
var _thumb := ""
## Hours of the day to render a skybox space at (arg "hours=13,18.5,0");
## empty = the space's own sky only.
var _hours: Array[float] = []
var _look: SpaceEnvironment
var _lights: SpaceLights
var _tree: SceneTree

## A space's thumbnail size (the app's Places.THUMB_SIZE).
const THUMB := Vector2i(320, 180)


func start(tree: SceneTree, args: PackedStringArray) -> void:
	_tree = tree
	root = tree.root
	_out = args[2]
	root.size = Vector2i(int(args[3]), int(args[4]))
	for a in args.slice(5):
		if a.begins_with("hours="):
			for h in a.trim_prefix("hours=").split(",", false):
				_hours.append(clampf(float(h), 0.0, 24.0))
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
			PortalLook.dress(node, QualityManager.Tier.HIGH, false)  # styled portals (v0.3 M16)
	await _show_logic(folder, manifest, result.root)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.current = true
	camera.far = 1000.0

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
	var f := FileAccess.open(_out.path_join("%s-stats.json" % space), FileAccess.WRITE)
	f.store_string(JSON.stringify(stats, "  ") + "\n")
	f.close()
	_tree.quit(0)


## The space's logic as logic.json starts it, without a room: panes
## (v0.2 M11-A; bindings are empty), prop sets (v0.3 M18) with their
## starting models and labels, and NPCs standing where they start (v0.3
## M17), their models read from the folder.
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
	logic.use(def)
	for i in 900:  # models load in the background; give them 15 s at most
		if not logic.sets.loading() and not logic.npcs.loading():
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


func _views(views: Dictionary, space: String, camera: Camera3D, suffix: String, stats: Dictionary) -> void:
	for v: Dictionary in views.get("views", []):
		var eye := Vector3(v.eye[0], v.eye[1], v.eye[2])
		var target := Vector3(v.target[0], v.target[1], v.target[2])
		camera.fov = float(v.get("fov", 60.0))
		camera.look_at_from_position(eye, target)
		_lights._pick()  # the lamps near this view
		for i in SETTLE_FRAMES:
			await _tree.process_frame
		await RenderingServer.frame_post_draw
		var name := "%s-%s%s.png" % [space, v.name, suffix]
		var img := root.get_texture().get_image()
		img.save_png(_out.path_join(name))
		if _thumb != "" and stats.is_empty():
			# The first view, shrunk in steps (sharper than one big step).
			while img.get_width() >= THUMB.x * 2:
				img.resize(img.get_width() / 2, img.get_height() / 2, Image.INTERPOLATE_CUBIC)
			img.resize(THUMB.x, THUMB.y, Image.INTERPOLATE_CUBIC)
			img.save_png(_thumb)
			print("shots: thumbnail %s" % _thumb)
		var key: String = v.name + suffix
		stats[key] = {
			"triangles": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
			"draw_calls": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		}
		print("shots: %s  %d triangles, %d draw calls" % [name, stats[key].triangles, stats[key].draw_calls])
