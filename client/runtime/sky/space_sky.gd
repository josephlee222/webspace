class_name SpaceSky
extends RefCounted
## One space's drawn sky (environment.skybox): the webspace_sky shader, its
## look from SkyPresets and the manifest, and the clock of a timed sky.
## SpaceEnvironment owns it, applies it to the space's Environment and Sun, and
## ticks it.

## Quality tiers (QualityManager.Tier order).
enum Tier { LOW, MID, HIGH }

const SHADERS := {
	&"half": preload("res://runtime/sky/webspace_sky.gdshader"),
	&"quarter": preload("res://runtime/sky/webspace_sky_quarter.gdshader"),
	&"inline": preload("res://runtime/sky/webspace_sky_inline.gdshader"),
}
## Per tier: where clouds are drawn, the lighting cubemap, how often a
## timed sky moves (s) and how often drifting clouds move (s; 0 = every
## frame, -1 = never). Low lights the space from the preset's ambient
## colour only, so its cubemap is never used.
const TIERS := {
	Tier.LOW: {"pass": &"quarter", "radiance": Sky.RADIANCE_SIZE_32, "process": Sky.PROCESS_MODE_QUALITY,
		"reflections": false, "clock_s": 5.0, "drift_s": -1.0},
	Tier.MID: {"pass": &"quarter", "radiance": Sky.RADIANCE_SIZE_64, "process": Sky.PROCESS_MODE_INCREMENTAL,
		"reflections": true, "clock_s": 1.0, "drift_s": 0.5},
	Tier.HIGH: {"pass": &"half", "radiance": Sky.RADIANCE_SIZE_128, "process": Sky.PROCESS_MODE_INCREMENTAL,
		"reflections": true, "clock_s": 0.25, "drift_s": 0.0},
}
## Clouds move this far (shader units) per second at speed 1, this way.
const DRIFT_PER_S := 0.006
const WIND := Vector2(1.0, 0.35)
## The global shader uniform the clouds read (project.godot shader_globals).
const CLOUD_OFFSET := &"ws_cloud_offset"
## The megacity skyline's windows twinkle on this global, stepped every
## TWINKLE_S (not on Low, where they stay still).
const TWINKLE := &"ws_twinkle"
## The megacity's glow on the night haze (linear), and how much of it shows
## by day.
const CITY_GLOW := Vector3(0.42, 0.16, 0.5)
const CITY_GLOW_DAY := 0.12
const MOON_COLOR := Color(0.9, 0.93, 1.0)
const TWINKLE_S := 0.5
## The sun's light fades out over this many degrees above the horizon (and
## the moon's in), so the switch between them never pops.
const LIGHT_FADE_DEG := 4.0

var material: ShaderMaterial
var sky: Sky
## The daytime look (preset plus the space's fields).
var day: Dictionary
## The look in force now.
var look: Dictionary
var horizon := 0
## A timed sky: the hour at Unix time 0 and the day's length (0 = still).
var timed := false
var hour0 := 12.0
var cycle_minutes := 0.0
var cloud_speed := 1.0
var tier: Tier = Tier.HIGH
## An image sky (skybox.image or cubemap) is showing: the look still lights
## the space, but the drawn sky stays off the Environment.
var replaced := false
## Drawn by the Compatibility renderer, which leaves colours as they are set
## (webspace_sky.gdshaderinc).
var _browser := false


## From the manifest's "look" dictionary (which holds "skybox").
static func from_look(space_look: Dictionary, quality: Tier, renderer := "") -> SpaceSky:
	var s := SpaceSky.new()
	var box: Dictionary = space_look.get("skybox", {})
	var preset := StringName(box.get("preset", SkyPresets.DEFAULT))
	var time: Dictionary = box.get("time", {})
	s.timed = time.has("hour") or float(time.get("cycle_minutes", 0.0)) > 0.0
	if s.timed and not SkyPresets.DAYTIME.has(preset):
		preset = SkyPresets.DEFAULT
	s.day = SkyPresets.with_space(SkyPresets.look(preset), space_look)
	s.hour0 = float(time.get("hour", s.day.hour))
	s.cycle_minutes = float(time.get("cycle_minutes", 0.0))
	s.cloud_speed = float(box.get("clouds", {}).get("speed", 1.0))
	s.horizon = maxi(SkyPresets.HORIZONS.find(StringName(box.get("horizon", "none"))), 0)
	if box.get("skyline", "") == "megacity":
		s.horizon = SkyPresets.HORIZONS.find(&"megacity")
	s.tier = quality
	s.material = ShaderMaterial.new()
	s.sky = Sky.new()
	s.sky.sky_material = s.material
	s.set_tier(quality, renderer)
	s.look = s.day if not s.timed else SkyPresets.at_hour(s.day, s.hour0)
	return s


## The shader variant and lighting cubemap for a tier. The Compatibility
## renderer has no low-resolution sky passes: clouds go inline there.
func set_tier(quality: Tier, renderer := "") -> void:
	tier = quality
	var t: Dictionary = TIERS[quality]
	if renderer == "":
		renderer = RenderingServer.get_current_rendering_method()
	_browser = renderer == "gl_compatibility"
	material.shader = SHADERS[&"inline" if _browser else t.pass]
	sky.radiance_size = t.radiance
	sky.process_mode = t.process


## The look at a moment (Unix seconds): a timed sky's hour, else the day.
func look_at(unix_seconds: float) -> Dictionary:
	if not timed:
		return day
	return SkyPresets.at_hour(day, SkyPresets.hour_at(unix_seconds, hour0, cycle_minutes))


## True when the sky changes over time and needs ticking.
func moving() -> bool:
	return timed and cycle_minutes > 0.0


## Seconds between clock ticks and between cloud drifts at this tier.
func clock_interval() -> float:
	return TIERS[tier].clock_s


func drift_interval() -> float:
	return TIERS[tier].drift_s if cloud_speed > 0.0 else -1.0


## A colour of the sky, which the shader works on as linear light.
func _set_colour(what: StringName, c: Color) -> void:
	material.set_shader_parameter(what, c.srgb_to_linear() if _browser else c)


## Shows `l` on the material, the Environment and the light.
func apply(l: Dictionary, env: Environment, light: DirectionalLight3D) -> void:
	look = l
	var moon_lit: bool = l.get("light_is_moon", false)
	var sun_dir := direction(l.sun_yaw, l.sun_elevation)
	var moon_dir := direction(l.get("moon_yaw", l.sun_yaw), l.get("moon_elevation", l.sun_elevation))
	var sun_up := smoothstep(-1.0, 1.0, float(l.sun_elevation))
	var m := material
	_set_colour(&"sky_top", l.top)
	_set_colour(&"sky_horizon", l.horizon)
	_set_colour(&"ground_color", l.ground)
	m.set_shader_parameter(&"sun_direction", sun_dir)
	_set_colour(&"sun_color", l.sun_color)
	m.set_shader_parameter(&"sun_amount", 0.0 if moon_lit and not timed else sun_up)
	_set_colour(&"moon_color", MOON_COLOR)
	_set_colour(&"glow_color", l.glow_color)
	m.set_shader_parameter(&"glow_amount", l.glow_amount)
	m.set_shader_parameter(&"moon_direction", sun_dir if moon_lit and not timed else moon_dir)
	var moon_up := 1.0 if moon_lit and not timed else smoothstep(-1.0, 1.0, -float(l.sun_elevation))
	m.set_shader_parameter(&"moon_amount", float(l.moon) * moon_up)
	m.set_shader_parameter(&"star_amount", l.stars)
	m.set_shader_parameter(&"cloud_cover", l.cloud_cover)
	_set_colour(&"cloud_color", l.cloud_color)
	_set_colour(&"cloud_shade", l.cloud_shade)
	m.set_shader_parameter(&"horizon_kind", horizon)
	_set_colour(&"horizon_color", l.horizon_color)
	# The megacity's windows light up and its glow grows as night falls.
	var dark := darkness()
	m.set_shader_parameter(&"window_amount", dark)
	m.set_shader_parameter(&"city_glow", CITY_GLOW * lerpf(CITY_GLOW_DAY, 1.0, dark))
	if env:
		if not replaced:
			env.background_mode = Environment.BG_SKY
			env.sky = sky
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = l.ambient_color
		# Nights keep a floor on the renderers that draw them darkest.
		var floor := NightFloor.for_renderer()
		env.ambient_light_energy = NightFloor.ambient(l.ambient_energy, l.ambient_color, floor.ambient)
		env.tonemap_exposure = NightFloor.exposure(darkness(), floor)
		env.reflected_light_source = (Environment.REFLECTION_SOURCE_SKY if TIERS[tier].reflections
				else Environment.REFLECTION_SOURCE_DISABLED)
		env.fog_enabled = float(l.fog_density) > 0.0
		env.fog_light_color = l.fog_color
		env.fog_density = l.fog_density
		env.fog_sky_affect = 0.0  # the shader draws its own haze
	if light:
		var body_elevation: float = absf(float(l.sun_elevation))
		var fade := 1.0 if not timed else clampf(body_elevation / LIGHT_FADE_DEG, 0.0, 1.0)
		var yaw: float = l.sun_yaw if not timed or not moon_lit else l.moon_yaw
		var elevation: float = l.sun_elevation if not timed or not moon_lit else l.moon_elevation
		light.transform.basis = SpaceEnvironment.sun_basis(yaw, maxf(elevation, 0.5))
		light.light_color = l.sun_color
		light.light_energy = float(l.sun_energy) * fade
		light.shadow_enabled = bool(l.shadows) and light.light_energy > 0.05


## Moves the clouds: `offset` is where they are now (SpaceEnvironment
## keeps it), returned after `seconds` of wind.
func drift(offset: Vector2, seconds: float) -> Vector2:
	var next := offset + WIND * DRIFT_PER_S * cloud_speed * seconds
	# Stay small so float precision never makes the clouds shimmer.
	next = Vector2(fposmod(next.x, 4096.0), fposmod(next.y, 4096.0))
	RenderingServer.global_shader_parameter_set(CLOUD_OFFSET, next)
	return next


## True when the skyline's windows twinkle (megacity, above Low).
func twinkles() -> bool:
	return SkyPresets.HORIZONS[horizon] == &"megacity" and tier != Tier.LOW


## Steps the windows' twinkle: `step` is the count so far, returned + 1.
static func twinkle(step: int) -> int:
	var next := (step + 1) % 4096
	RenderingServer.global_shader_parameter_set(TWINKLE, float(next))
	return next


## How dark it is, 0 (day) to 1 (night): SpaceLights turns lamps on.
func darkness() -> float:
	if look.is_empty():
		return 0.0
	if not timed:
		return 1.0 if look.get("light_is_moon", false) else 0.0
	return 1.0 - smoothstep(SkyPresets.NIGHT_FROM, SkyPresets.DAY_FROM * 0.5, float(look.sun_elevation))


## Unit vector towards a body at (yaw, elevation) in degrees: the opposite
## of the way its light travels (SpaceEnvironment.sun_basis).
static func direction(yaw_deg: float, elevation_deg: float) -> Vector3:
	return SpaceEnvironment.sun_basis(yaw_deg, elevation_deg).z.normalized()
