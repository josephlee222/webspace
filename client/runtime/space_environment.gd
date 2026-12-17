class_name SpaceEnvironment
extends Node
## A space's sky and light (manifest environment.sky, sky_colors, sun,
## ambient, fog and edges; voxel plan VX-1).
##
## The app's own look (WorldEnvironment and Sun in app.tscn) is the
## default: every part a manifest leaves out keeps it, and reset() puts all
## of it back when the space closes. The app's Environment is never edited:
## a space gets its own copy, so leaving a space cannot leak its fog or sky
## into the next one.
##
## The sky image arrives after the space (SpaceRuntime.sky_ready) and is
## decoded on a worker thread; the sky colours show until then.

## The space asks for crisp edges (environment.edges "crisp", voxel art);
## QualityManager decides what the device can afford.
signal edges_changed(crisp: bool)
## A sky image is showing (tests, the debug menu).
signal sky_image_shown(url: String)

## Sky images larger than this, on either side or in bytes, are not shown.
const MAX_SKY_SIDE := 8192
const MAX_SKY_BYTES := 32 * 1024 * 1024

var world: WorldEnvironment
var sun: DirectionalLight3D
## The look in force: the manifest's "look" dictionary ({} = app defaults).
var look: Dictionary = {}
var crisp_edges := false

var _base_env: Environment
var _base_sun := {}
var _sky_url := ""  # the image the open space wants
var _decode_task := -1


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


## Shows a space's look: the manifest dictionary from SpaceNavigator
## (keys "look" and "sky"; both optional).
func apply(manifest: Dictionary) -> void:
	if world == null:
		return
	reset()
	look = manifest.get("look", {})
	_sky_url = String(manifest.get("sky", ""))
	if look.has("sky_colors") or look.has("ambient") or look.has("fog"):
		var env := _own_environment()
		_apply_sky_colors(env, look.get("sky_colors", {}))
		_apply_ambient(env, look.get("ambient", {}))
		_apply_fog(env, look.get("fog", {}))
	_apply_sun(look.get("sun", {}))
	_set_edges(String(look.get("edges", "")) == "crisp")


## Back to the app's own look (start page, a closed space).
func reset() -> void:
	look = {}
	_sky_url = ""
	if world == null:
		return
	world.environment = _base_env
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


func _exit_tree() -> void:
	_wait_for_decode()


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
	var env := _own_environment()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	sky_image_shown.emit(url)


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
