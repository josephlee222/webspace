class_name SpaceWeather
extends Node3D
## A space's weather (environment.weather, 0.4.0 M24-B): rain falling round
## the camera, wet ground and rain rings on water, and a rain loop.
##
## Rain is GPU particles in a box that moves with the camera (DROPS per
## quality tier; none on Low). Wet ground lowers the roughness of plain
## materials (apply_to_scene, once per loaded scene or chunk) and, through
## the global ws_wet, of voxels lit by baked neon (voxel_lit.gdshader),
## facing up the most. Water draws rain rings while the global ws_rain is
## above 0. Reduce motion stops the falling drops and the rings; the wet
## look and the sound stay. SpaceEnvironment owns it.

enum Tier { LOW, MID, HIGH }

## Drops at full rain, per tier (the Neon City budget table).
const DROPS := {Tier.LOW: 0, Tier.MID: 2000, Tier.HIGH: 6000}
## The box of rain round the camera, metres, and how fast drops fall (m/s).
const BOX := Vector3(36.0, 22.0, 36.0)
const FALL_SPEED := 9.0
## A drop's streak, metres.
const DROP_SIZE := Vector2(0.018, 0.5)
const DROP_COLOR := Color(0.78, 0.84, 0.95, 0.32)
## Plain materials, fully wet, keep this much of their roughness.
const WET_ROUGHNESS := 0.35
const WET_META := &"ws_wet"
const RAIN_GLOBAL := &"ws_rain"
const WET_GLOBAL := &"ws_wet"
## The rain loop's level at full rain (dB) and at the lightest.
const SOUND_DB := -8.0
const SOUND_LIGHT_DB := -24.0

var rain := 0.0
var wet := 0.0
## Wind slanting the rain, m/s along the ground.
var wind := Vector2.ZERO
var tier: Tier = Tier.HIGH
## Reduce motion: no falling drops or rings.
var still := false
## Follows this node; null means the viewport's camera.
var viewer: Node3D

var _particles: GPUParticles3D
var _sound: AudioStreamPlayer


func _ready() -> void:
	set_process(false)
	still = Motion.reduce_motion
	Motion.reduce_motion_changed.connect(set_still)
	_set_globals()


## Shows a space's weather from its look dictionary ("weather" optional).
func apply(look: Dictionary) -> void:
	var w: Dictionary = look.get("weather", {})
	rain = clampf(float(w.get("rain", 0.0)), 0.0, 1.0)
	wet = clampf(float(w.get("wet", rain)), 0.0, 1.0)  # rain wets the ground unless told otherwise
	var yaw := deg_to_rad(float(w.get("wind_yaw", 0.0)))
	wind = Vector2(-sin(yaw), -cos(yaw)) * clampf(float(w.get("wind", 0.0)), 0.0, 30.0)
	_refresh()


## Dry again (start page, a closed space).
func reset() -> void:
	rain = 0.0
	wet = 0.0
	wind = Vector2.ZERO
	_refresh()


func set_tier(t: int) -> void:
	tier = t as Tier
	_refresh()


func set_still(on: bool) -> void:
	still = on
	_refresh()


## Drops falling now (0 when dry, on Low, or holding still).
func drops() -> int:
	return 0 if still or rain <= 0.0 else int(round(DROPS[tier] * rain))


## Wets the plain materials of a loaded scene or chunk (once each).
func apply_to_scene(root: Node) -> void:
	if wet <= 0.0 or root == null:
		return
	var keep := lerpf(1.0, WET_ROUGHNESS, wet)
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var m := mi.get_active_material(i) as BaseMaterial3D
			if m and not m.has_meta(WET_META) and m.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED:
				m.set_meta(WET_META, m.roughness)
				m.roughness *= keep


func _refresh() -> void:
	_set_globals()
	var n := drops()
	if n > 0:
		_make_rain()
		_particles.amount = n
		var fall := Vector3(wind.x, -FALL_SPEED, wind.y)
		var pm := _particles.process_material as ParticleProcessMaterial
		pm.direction = fall.normalized()
		pm.initial_velocity_min = fall.length()
		pm.initial_velocity_max = fall.length() * 1.1
		_particles.emitting = true
		_particles.visible = true
	elif _particles:
		_particles.emitting = false
		_particles.visible = false
	_set_sound()
	set_process(n > 0)


func _set_globals() -> void:
	RenderingServer.global_shader_parameter_set(RAIN_GLOBAL, 0.0 if still else rain)
	RenderingServer.global_shader_parameter_set(WET_GLOBAL, wet)


func _make_rain() -> void:
	if _particles:
		return
	_particles = GPUParticles3D.new()
	_particles.name = "Rain"
	_particles.local_coords = true  # the box moves with the camera, drops and all
	_particles.lifetime = BOX.y / FALL_SPEED
	_particles.preprocess = _particles.lifetime
	# Drops start in a thin layer at the top of the box (where the emitter
	# sits) and fall through it in one lifetime, so the whole box round the
	# camera is evenly full of rain.
	_particles.position.y = BOX.y * 0.5
	_particles.visibility_aabb = AABB(Vector3(-BOX.x * 0.5, -BOX.y, -BOX.z * 0.5), BOX).grow(2.0)
	_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(BOX.x * 0.5, 0.1, BOX.z * 0.5)
	pm.gravity = Vector3.ZERO
	pm.spread = 2.0
	_particles.process_material = pm
	var quad := QuadMesh.new()
	quad.size = DROP_SIZE
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	mat.albedo_color = DROP_COLOR
	quad.material = mat
	_particles.draw_pass_1 = quad
	add_child(_particles)


func _set_sound() -> void:
	if rain <= 0.0:
		if _sound:
			_sound.stop()
		return
	if _sound == null:
		_sound = AudioStreamPlayer.new()
		_sound.name = "RainLoop"
		_sound.bus = Sfx.SPACE
		add_child(_sound)
	_sound.volume_db = lerpf(SOUND_LIGHT_DB, SOUND_DB, rain)
	if _sound.stream == null:
		_sound.stream = RainSound.ready()
	if _sound.stream == null:
		var me: WeakRef = weakref(self)
		var make := func() -> void:
			RainSound.make()
			var w: SpaceWeather = me.get_ref()
			if w:
				w._set_sound.call_deferred()
		WorkerThreadPool.add_task(make, false, "rain loop")
		return
	if not _sound.playing and is_inside_tree():
		_sound.play()


func _process(_delta: float) -> void:
	var v := viewer if viewer else get_viewport().get_camera_3d() as Node3D
	if v and v.is_inside_tree():
		global_position = v.global_position


func _exit_tree() -> void:
	RenderingServer.global_shader_parameter_set(RAIN_GLOBAL, 0.0)
	RenderingServer.global_shader_parameter_set(WET_GLOBAL, 0.0)
