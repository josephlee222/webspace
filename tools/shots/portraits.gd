extends SceneTree
## Renders a portrait of each built-in avatar (head and shoulders, on a
## clear background) for Settings > You (v0.2 M7.22). Run through
## `python tools/build.py portraits`, which passes:
##   -- <output folder> <size in px>
## Writes <name>.png per avatar in AvatarCatalog.MODELS.

const RENDER := 2  # rendered this many times larger, then shrunk (smooth edges)
const SETTLE_FRAMES := 6
## Where the camera looks: the middle of the head (v0.3.1 voxel heads are
## about 10% bigger than the old ones, which framed at 1.58 m).
const LOOK_AT_Y := 1.70

var _out := ""
var _size := 256


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		push_error("portraits.gd: want <output folder> <size>")
		quit(2)
		return
	_out = args[0]
	_size = int(args[1])
	_run.call_deferred()


func _run() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(_size, _size) * RENDER
	vp.transparent_bg = true
	vp.msaa_3d = Viewport.MSAA_4X
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_CLEAR_COLOR
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.85, 0.88, 1.0)
	env.environment.ambient_light_energy = 0.75
	env.environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	vp.add_child(env)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-30, 200, 0)
	key.light_energy = 1.3
	vp.add_child(key)
	var cam := Camera3D.new()
	cam.fov = 26.0
	vp.add_child(cam)
	# Avatars face -Z (glTF front): the camera stands in front, a little
	# to the side and above, framing from the top of the hair (a bun or a
	# cap button near 2 m on the voxel built-ins, v0.3.1) to the shoulders.
	cam.look_at_from_position(Vector3(-0.35, 1.82, -1.75), Vector3(0, LOOK_AT_Y, 0))
	var models: Dictionary = load("res://avatar/avatar_catalog.gd").MODELS
	for avatar_name: StringName in models:
		var scene := load(models[avatar_name]) as PackedScene
		if scene == null:
			push_error("portraits.gd: %s is missing (python tools/build.py assets)" % models[avatar_name])
			quit(1)
			return
		var body := scene.instantiate()
		vp.add_child(body)
		var player := body.find_child("AnimationPlayer", true, false) as AnimationPlayer
		if player:
			for anim: String in ["idle", "Idle"]:
				if player.has_animation(anim):
					player.play(anim)
					player.seek(0.0, true)
					player.pause()
		for i in SETTLE_FRAMES:
			await process_frame
		await RenderingServer.frame_post_draw
		var img := vp.get_texture().get_image()
		img.resize(_size, _size, Image.INTERPOLATE_LANCZOS)
		img.save_png(_out.path_join("%s.png" % avatar_name))
		print("portraits: %s.png" % avatar_name)
		vp.remove_child(body)
		body.free()
	quit(0)
