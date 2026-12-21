class_name SpaceEnvironment
extends Node
## A space's sky and light (manifest environment.sky, sky_colors, sun,
## ambient, fog and edges; voxel plan VX-1), and the drawn sky of
## environment.skybox (v0.2 M8: SpaceSky, SkyPresets).
##
## A space with a skybox gets the webspace_sky shader: a preset look with
## the space's own fields on top, ticked here when its day cycles or its
## clouds drift. `clock` gives the time (the room's server clock in a room,
## so everyone sees the same hour), `set_quality` the tier.
##
## The app's own look (WorldEnvironment and Sun in app.tscn) is the
## default: every part a manifest leaves out keeps it, and reset() puts all
## of it back when the space closes. The app's Environment is never edited:
## a space gets its own copy, so leaving a space cannot leak its fog or sky
## into the next one.
##
## The weather (environment.weather: rain, wet ground) is SpaceWeather,
## a child kept here.
##
## The sky image arrives after the space (SpaceRuntime.sky_ready) and is
## decoded on a worker thread; the sky colours show until then.

## The space asks for crisp edges (environment.edges "crisp", voxel art);
## QualityManager decides what the device can afford.
signal edges_changed(crisp: bool)
## A sky image is showing (tests, the debug menu).
signal sky_image_shown(url: String)
## How dark the drawn sky is, 0 (day) to 1 (night); lamps follow it (M8-B).
signal darkness_changed(amount: float)

## Sky images larger than this, on either side or in bytes, are not shown.
const MAX_SKY_SIDE := 8192
const MAX_SKY_BYTES := 32 * 1024 * 1024
const CUBEMAP_SHADER := preload("res://runtime/sky/sky_cubemap.gdshader")
## Under water: exponential fog this dense (about 4 m of view).
const UNDERWATER_FOG := 0.35
## Bloom: how strong, and how bright a pixel must be to glow.
const BLOOM_INTENSITY := 0.6
const BLOOM_THRESHOLD := 0.9
## Water's sky shine (WsWater.set_sky) and its colour without a sky.
const WATER_SHINE := 0.8
const DEFAULT_WATER_SKY := Color(0.72, 0.84, 0.94)

var world: WorldEnvironment
var sun: DirectionalLight3D
## The look in force: the manifest's "look" dictionary ({} = app defaults).
var look: Dictionary = {}
var crisp_edges := false
## The open space's drawn sky (environment.skybox), or null.
var space_sky: SpaceSky
## func() -> float, Unix seconds: the device clock, or the room's.
var clock: Callable = Time.get_unix_time_from_system
## Settings > Display > Animated sky: off keeps the clouds still.
var animated := true
var quality_tier: SpaceSky.Tier = SpaceSky.Tier.HIGH
var darkness := 0.0
## The camera is under water (SpaceWater): fog takes the water's colour.
var underwater := false
## Rain and wet ground (0.4.0 M24-B).
var weather: SpaceWeather

var _base_env: Environment
var _base_sun := {}
var _sky_url := ""  # the image the open space wants
var _decode_task := -1
var _faces_url := ""  # the first cubemap face the open space wants
var _cloud_offset := Vector2.ZERO
var _clock_left := 0.0
var _drift_left := 0.0
var _twinkle_left := 0.0
var _twinkle := 0
var _water_color := Color.BLACK
var _dry_fog := {}  # the fog to put back when the camera surfaces


func _init() -> void:
	weather = B.named(SpaceWeather.new(), "Weather")
	add_child(weather)


func _ready() -> void:
	set_process(false)
	# Neon signs hold steady while Reduce motion is on (0.4.0 M20-A).
	WsNeon.set_motion(not Motion.reduce_motion)
	Motion.reduce_motion_changed.connect(func(on: bool) -> void: WsNeon.set_motion(not on))


## Takes the app's WorldEnvironment and Sun; their settings now are the
## defaults that reset() restores.
func attach(world_environment: WorldEnvironment, light: DirectionalLight3D) -> void:
	world = world_environment
	sun = light
	_base_env = world.environment
	_base_sun = {
		"basis": sun.transform.basis,
		"color": sun.light_color,
		"energy": sun.light_energy,
		"shadows": sun.shadow_enabled,
	}


## Shows each space `runtime` opens with its look (sky, sun, weather on
## its scene and chunks) and goes back to the app's own when it closes.
func follow(runtime: SpaceRuntime) -> void:
	runtime.loaded.connect(func(_url: String, m: Dictionary, root: Node3D, _at: Transform3D, _info: SpaceInfo) -> void:
		apply(m)
		weather.apply_to_scene(root))
	if runtime.chunks:
		runtime.chunks.chunk_loaded.connect(func(_id: String, root: Node3D) -> void: weather.apply_to_scene(root))
	runtime.closed.connect(reset)
	runtime.sky_ready.connect(show_sky_image)
	runtime.sky_faces_ready.connect(show_sky_faces)


## Settings > Display > Animated sky (the app calls this).
func bind_settings() -> void:
	Settings.on(UserSettings.ANIMATED_SKY, func(v: Variant) -> void: animated = bool(v))


## Shows a space's look: the manifest dictionary from SpaceNavigator
## (keys "look" and "sky"; both optional).
func apply(manifest: Dictionary) -> void:
	if world == null:
		return
	reset()
	look = manifest.get("look", {})
	weather.apply(look)
	_sky_url = String(manifest.get("sky", ""))
	var faces: PackedStringArray = manifest.get("sky_faces", PackedStringArray())
	_faces_url = faces[0] if faces.size() == 6 else ""
	_set_edges(String(look.get("edges", "")) == "crisp")
	if look.has("skybox"):
		space_sky = SpaceSky.from_look(look, quality_tier)
		_own_environment()
		_tick_sky()
		set_process(space_sky.moving() or space_sky.drift_interval() >= 0.0 or space_sky.twinkles())
		return
	if look.has("sky_colors") or look.has("ambient") or look.has("fog"):
		var env := _own_environment()
		_apply_sky_colors(env, look.get("sky_colors", {}))
		_apply_ambient(env, look.get("ambient", {}))
		_apply_fog(env, look.get("fog", {}))
	_apply_sun(look.get("sun", {}))
	_update_water_sky()


## Back to the app's own look (start page, a closed space).
func reset() -> void:
	look = {}
	_sky_url = ""
	_faces_url = ""
	space_sky = null
	set_process(false)
	weather.reset()
	_set_darkness(0.0)
	underwater = false
	_dry_fog = {}
	if world == null:
		return
	world.environment = _base_env
	_update_water_sky()
	if sun and not _base_sun.is_empty():
		sun.transform.basis = _base_sun.basis
		sun.light_color = _base_sun.color
		sun.light_energy = _base_sun.energy
		sun.shadow_enabled = _base_sun.shadows
	_set_edges(false)


## SpaceRuntime.sky_ready: decodes the image on a worker thread, then shows
## it if the same space is still open.
func show_sky_image(url: String, path: String) -> void:
	if url == "" or url != _sky_url:
		return
	_wait_for_decode()
	_decode_task = WorkerThreadPool.add_task(_decode_task_body.bind(url, path), false, "sky image")


## SpaceRuntime.sky_faces_ready: the six cubemap faces (+X -X +Y -Y +Z -Z)
## are decoded on a worker thread, then shown if the space is still open.
func show_sky_faces(urls: PackedStringArray, paths: PackedStringArray) -> void:
	if urls.size() != 6 or paths.size() != 6 or urls[0] != _faces_url:
		return
	_wait_for_decode()
	_decode_task = WorkerThreadPool.add_task(_decode_faces_body.bind(urls[0], paths), false, "sky faces")


## The quality tier (QualityManager.tier_changed): the sky's shader
## variant, lighting cubemap and how often it moves.
func set_quality(tier: int) -> void:
	quality_tier = tier as SpaceSky.Tier
	weather.set_tier(tier)
	if space_sky:
		space_sky.set_tier(quality_tier)
		_tick_sky()
		set_process(space_sky.moving() or space_sky.drift_interval() >= 0.0 or space_sky.twinkles())
	_update_water_sky()


## SpaceLights: bloom (the Environment's glow) around bright lamps and
## glowing cubes, from Medium quality.
func set_bloom(on: bool) -> void:
	if world == null or world.environment == null:
		return
	if not on and world.environment == _base_env:
		return  # the app's own look has no bloom to turn off
	var env := _own_environment()
	env.glow_enabled = on
	if on:
		env.glow_intensity = BLOOM_INTENSITY
		env.glow_bloom = 0.0
		env.glow_hdr_threshold = BLOOM_THRESHOLD
		env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT


## SpaceWater: the camera went under water (fog in the water's colour) or
## came back up (the space's own fog returns).
func set_underwater(on: bool, water_color: Color) -> void:
	if world == null or on == underwater:
		return
	underwater = on
	_water_color = water_color
	var env := _own_environment()
	if on:
		_dry_fog = {"enabled": env.fog_enabled, "color": env.fog_light_color, "density": env.fog_density,
			"sky": env.fog_sky_affect, "mode": env.fog_mode}
		_apply_underwater(env)
	elif not _dry_fog.is_empty():
		env.fog_enabled = _dry_fog.enabled
		env.fog_light_color = _dry_fog.color
		env.fog_density = _dry_fog.density
		env.fog_sky_affect = _dry_fog.sky
		env.fog_mode = _dry_fog.mode
		_dry_fog = {}


func _apply_underwater(env: Environment) -> void:
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = _water_color.darkened(0.35)
	env.fog_density = UNDERWATER_FOG
	env.fog_sky_affect = 1.0


## The colour water shines with at grazing angles: the sky's horizon. No
## shine on Low quality (the water stays its own colour).
func _update_water_sky() -> void:
	var horizon := DEFAULT_WATER_SKY
	if space_sky and space_sky.look.has("horizon"):
		horizon = space_sky.look.horizon
	elif world and world.environment and world.environment.sky:
		var m := world.environment.sky.sky_material as ProceduralSkyMaterial
		if m:
			horizon = m.sky_horizon_color
	WsWater.set_sky(horizon, 0.0 if quality_tier == SpaceSky.Tier.LOW else WATER_SHINE)


func _process(delta: float) -> void:
	if space_sky == null:
		set_process(false)
		return
	if space_sky.moving():
		_clock_left -= delta
		if _clock_left <= 0.0:
			_tick_sky()
	var every := space_sky.drift_interval()
	if animated and every >= 0.0:
		_drift_left -= delta
		if _drift_left <= 0.0:
			_cloud_offset = space_sky.drift(_cloud_offset, maxf(every, delta))
			_drift_left = every
	if animated and not Motion.reduce_motion and space_sky.twinkles():
		_twinkle_left -= delta
		if _twinkle_left <= 0.0:
			_twinkle = SpaceSky.twinkle(_twinkle)
			_twinkle_left = SpaceSky.TWINKLE_S


## Shows the drawn sky at the clock's time.
func _tick_sky() -> void:
	if space_sky == null or world == null:
		return
	_clock_left = space_sky.clock_interval()
	var env := _own_environment()
	space_sky.apply(space_sky.look_at(float(clock.call())), env, sun)
	if underwater:
		_apply_underwater(env)  # the sky's fog must not clear the water's
	_set_darkness(space_sky.darkness())
	_update_water_sky()


func _set_darkness(amount: float) -> void:
	if not is_equal_approx(amount, darkness):
		darkness = amount
		darkness_changed.emit(amount)


func _exit_tree() -> void:
	_wait_for_decode()


func _decode_faces_body(url: String, paths: PackedStringArray) -> void:
	var images: Array[Image] = []
	for p in paths:
		var img := decode_sky(p)
		if img == null or (not images.is_empty() and (img.get_size() != images[0].get_size()
				or img.get_format() != images[0].get_format() or img.get_width() != img.get_height())):
			images.clear()
			break
		images.append(img)
	_faces_decoded.call_deferred(url, images)


func _faces_decoded(url: String, images: Array[Image]) -> void:
	_wait_for_decode()
	if images.size() != 6 or url != _faces_url or world == null:
		return
	var cube := Cubemap.new()
	if cube.create_from_images(images) != OK:
		return
	var material := ShaderMaterial.new()
	material.shader = CUBEMAP_SHADER
	material.set_shader_parameter(&"faces", cube)
	var sky := Sky.new()
	sky.sky_material = material
	_show_image_sky(sky)
	sky_image_shown.emit(url)


func _decode_task_body(url: String, path: String) -> void:
	var img := decode_sky(path)
	_sky_decoded.call_deferred(url, img)


func _sky_decoded(url: String, img: Image) -> void:
	_wait_for_decode()
	if img == null or url != _sky_url or world == null:
		return
	var material := PanoramaSkyMaterial.new()
	material.panorama = ImageTexture.create_from_image(img)
	var sky := Sky.new()
	sky.sky_material = material
	_show_image_sky(sky)
	sky_image_shown.emit(url)


## An image sky (panorama or cubemap) replaces the drawn one; a skybox's
## light, ambient and fog stay.
func _show_image_sky(sky: Sky) -> void:
	var env := _own_environment()
	if space_sky:
		space_sky.replaced = true
		sky.radiance_size = space_sky.sky.radiance_size
		sky.process_mode = space_sky.sky.process_mode
	env.background_mode = Environment.BG_SKY
	env.sky = sky


func _wait_for_decode() -> void:
	if _decode_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_decode_task)
		_decode_task = -1


## Reads a PNG, JPEG, WebP or KTX/KTX2 sky image (any thread). Null when the
## file is unreadable, of another kind, or too large.
static func decode_sky(path: String) -> Image:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() > MAX_SKY_BYTES:
		return null
	var data := f.get_buffer(f.get_length())
	var img := Image.new()
	var err := ImageKind.decode(data, img)
	if ImageKind.of(data) in [ImageKind.KTX, ImageKind.KTX2]:
		err = img.load_ktx_from_buffer(data)
	if err != OK or img.is_empty() or maxi(img.get_width(), img.get_height()) > MAX_SKY_SIDE:
		return null
	return img


## The environment the space may change: a copy of the app's, made once
## per space.
func _own_environment() -> Environment:
	if world.environment == _base_env:
		world.environment = _base_env.duplicate(true) as Environment
	return world.environment


func _apply_sky_colors(env: Environment, colors: Dictionary) -> void:
	if colors.is_empty():
		return
	var material := env.sky.sky_material as ProceduralSkyMaterial if env.sky else null
	if material == null:
		material = ProceduralSkyMaterial.new()
		env.sky = Sky.new()
		env.sky.sky_material = material
		env.background_mode = Environment.BG_SKY
	if colors.has("top"):
		material.sky_top_color = Color.html(colors.top)
	if colors.has("horizon"):
		material.sky_horizon_color = Color.html(colors.horizon)
		material.ground_horizon_color = Color.html(colors.horizon)
	if colors.has("ground"):
		material.ground_bottom_color = Color.html(colors.ground)


func _apply_ambient(env: Environment, ambient: Dictionary) -> void:
	if ambient.has("color"):
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = Color.html(ambient.color)
	if ambient.has("energy"):
		env.ambient_light_energy = float(ambient.energy)


func _apply_fog(env: Environment, fog: Dictionary) -> void:
	if fog.has("color"):
		env.fog_light_color = Color.html(fog.color)
	if fog.has("density"):
		env.fog_density = float(fog.density)
		env.fog_enabled = env.fog_density > 0.0


func _apply_sun(s: Dictionary) -> void:
	if sun == null or s.is_empty():
		return
	if s.has("yaw") or s.has("elevation"):
		var now := sun_angles(sun.transform.basis)
		sun.transform.basis = sun_basis(float(s.get("yaw", now.x)), float(s.get("elevation", now.y)))
	if s.has("color"):
		sun.light_color = Color.html(s.color)
	if s.has("energy"):
		sun.light_energy = float(s.energy)
	if s.has("shadows"):
		sun.shadow_enabled = bool(s.shadows)


func _set_edges(crisp: bool) -> void:
	if crisp != crisp_edges:
		crisp_edges = crisp
		WsWater.set_crisp(crisp)
		edges_changed.emit(crisp)


## The light's basis for a manifest sun: yaw turns about +Y (0 = the light
## travels towards -Z), elevation is degrees above the horizon.
static func sun_basis(yaw_deg: float, elevation_deg: float) -> Basis:
	return Basis.from_euler(Vector3(-deg_to_rad(elevation_deg), deg_to_rad(yaw_deg), 0.0))


## (yaw, elevation) in degrees of a light's basis; the inverse of sun_basis.
static func sun_angles(b: Basis) -> Vector2:
	var travel := -b.z.normalized()
	var yaw := rad_to_deg(atan2(-travel.x, -travel.z))
	var elevation := rad_to_deg(asin(clampf(-travel.y, -1.0, 1.0)))
	return Vector2(yaw, elevation)
