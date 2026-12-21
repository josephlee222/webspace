class_name SkyPresets
extends RefCounted
## The named looks a space picks with environment.skybox.preset, and the
## day-and-night blend that environment.skybox.time drives (v0.2 M8).
##
## A look is a flat Dictionary (the keys of PRESETS): colours as Color, the
## rest as numbers. In a still sky with light_is_moon (night), sun_yaw and
## sun_elevation place the moon, which then lights the space. A preset sets the sky, sun, ambient light, fog, clouds and
## horizon together; every field the space gives overrides it (with_space).
## Presets ship in the app, so a space never downloads one.

## The presets, in the order docs and tools list them.
const NAMES: Array[StringName] = [&"day", &"pastel", &"sunset", &"night", &"overcast"]
## A skybox without a preset.
const DEFAULT := &"day"
## The silhouettes the sky shader can draw (webspace_sky.gdshaderinc
## horizon_kind uses the index). "megacity" comes from skybox.skyline
## (0.4.0), drawn over a "city" horizon that older apps keep.
const HORIZONS: Array[StringName] = [&"none", &"hills", &"city", &"trees", &"megacity"]
## Daytime presets; a timed sky with another preset uses DEFAULT by day.
const DAYTIME: Array[StringName] = [&"day", &"pastel", &"overcast"]

## Sun height (degrees) where each key of the day-and-night blend is whole.
const DAY_FROM := 15.0
const SUNSET_AT := 0.0
const NIGHT_FROM := -8.0
## Degrees the sun turns per hour.
const DEG_PER_HOUR := 15.0

const PRESETS := {
	&"day": {
		"top": "#4f8fdc", "horizon": "#cfe4f6", "ground": "#8a9a7a",
		"sun_yaw": 35.0, "sun_elevation": 55.0, "sun_color": "#fff4e0", "sun_energy": 1.2, "shadows": true,
		"ambient_color": "#dbe7ff", "ambient_energy": 0.6, "fog_color": "#cfe4f6", "fog_density": 0.0,
		"cloud_cover": 0.35, "cloud_color": "#ffffff", "cloud_shade": "#c6d4e8",
		"glow_color": "#ffe2b0", "glow_amount": 0.25, "stars": 0.0, "moon": 0.0,
		"horizon_color": "#86a894", "hour": 13.0, "light_is_moon": false,
	},
	&"pastel": {
		"top": "#86b6ec", "horizon": "#fbe4d6", "ground": "#a3b393",
		"sun_yaw": -35.0, "sun_elevation": 50.0, "sun_color": "#fff0d8", "sun_energy": 1.1, "shadows": true,
		"ambient_color": "#dfe2ff", "ambient_energy": 0.65, "fog_color": "#fbe4d6", "fog_density": 0.0,
		"cloud_cover": 0.4, "cloud_color": "#ffffff", "cloud_shade": "#efd3df",
		"glow_color": "#ffd2bd", "glow_amount": 0.3, "stars": 0.0, "moon": 0.0,
		"horizon_color": "#9cc4a8", "hour": 11.0, "light_is_moon": false,
	},
	&"sunset": {
		"top": "#3f4f92", "horizon": "#ffa66c", "ground": "#5a4a55",
		"sun_yaw": -60.0, "sun_elevation": 6.0, "sun_color": "#ffb070", "sun_energy": 0.9, "shadows": true,
		"ambient_color": "#ffc7a8", "ambient_energy": 0.5, "fog_color": "#f0a07a", "fog_density": 0.0,
		"cloud_cover": 0.45, "cloud_color": "#ffd0ae", "cloud_shade": "#8d6b92",
		"glow_color": "#ff935a", "glow_amount": 0.75, "stars": 0.0, "moon": 0.0,
		"horizon_color": "#6b5878", "hour": 18.6, "light_is_moon": false,
	},
	&"night": {
		"top": "#060a1d", "horizon": "#1b2746", "ground": "#0c0f18",
		"sun_yaw": 150.0, "sun_elevation": 40.0, "sun_color": "#a3b6ff", "sun_energy": 0.25, "shadows": true,
		"ambient_color": "#2c3762", "ambient_energy": 0.4, "fog_color": "#1b2746", "fog_density": 0.0,
		"cloud_cover": 0.25, "cloud_color": "#2c3454", "cloud_shade": "#141a2c",
		"glow_color": "#3a4a82", "glow_amount": 0.1, "stars": 1.0, "moon": 1.0,
		"horizon_color": "#141b2f", "hour": 0.0, "light_is_moon": true,
	},
	&"overcast": {
		"top": "#97a3b0", "horizon": "#c8ced4", "ground": "#7d837a",
		"sun_yaw": 20.0, "sun_elevation": 45.0, "sun_color": "#e6e8ea", "sun_energy": 0.55, "shadows": false,
		"ambient_color": "#c4ccd4", "ambient_energy": 0.9, "fog_color": "#c8ced4", "fog_density": 0.006,
		"cloud_cover": 0.85, "cloud_color": "#e4e7eb", "cloud_shade": "#99a0aa",
		"glow_color": "#f2efe8", "glow_amount": 0.05, "stars": 0.0, "moon": 0.0,
		"horizon_color": "#8a948c", "hour": 12.0, "light_is_moon": false,
	},
}


## A preset's look (Colors parsed); DEFAULT for a name this app lacks.
static func look(preset: StringName) -> Dictionary:
	var src: Dictionary = PRESETS.get(preset, PRESETS[DEFAULT])
	var out := {}
	for k: String in src:
		var v: Variant = src[k]
		out[k] = Color.html(v) if v is String else v
	return out


## The preset with the space's own fields on top: the manifest "look"
## dictionary (sky_colors, sun, ambient, fog, skybox.clouds).
static func with_space(base: Dictionary, space: Dictionary) -> Dictionary:
	var out := base.duplicate()
	var sky: Dictionary = space.get("sky_colors", {})
	for k: String in ["top", "horizon", "ground"]:
		if sky.has(k):
			out[k] = Color.html(sky[k])
	var sun: Dictionary = space.get("sun", {})
	for k: String in ["yaw", "elevation", "energy"]:
		if sun.has(k):
			out["sun_" + k] = float(sun[k])
	if sun.has("color"):
		out.sun_color = Color.html(sun.color)
	if sun.has("shadows"):
		out.shadows = bool(sun.shadows)
	var ambient: Dictionary = space.get("ambient", {})
	if ambient.has("color"):
		out.ambient_color = Color.html(ambient.color)
	if ambient.has("energy"):
		out.ambient_energy = float(ambient.energy)
	var fog: Dictionary = space.get("fog", {})
	if fog.has("color"):
		out.fog_color = Color.html(fog.color)
	if fog.has("density"):
		out.fog_density = float(fog.density)
	var clouds: Dictionary = space.get("skybox", {}).get("clouds", {})
	if clouds.has("cover"):
		out.cloud_cover = float(clouds.cover)
	if clouds.has("color"):
		out.cloud_color = Color.html(clouds.color)
	return out


## Between two looks: colours and numbers blend, the rest switches half way.
static func blend(a: Dictionary, b: Dictionary, t: float) -> Dictionary:
	t = clampf(t, 0.0, 1.0)
	var out := {}
	for k: String in a:
		var x: Variant = a[k]
		var y: Variant = b.get(k, x)
		if x is Color:
			out[k] = (x as Color).lerp(y, t)
		elif x is float:
			out[k] = lerpf(x, float(y), t)
		else:
			out[k] = y if t >= 0.5 else x
	return out


## The sun's height (degrees) at an hour, peaking at `peak` at noon.
static func sun_elevation_at(hour: float, peak: float) -> float:
	return peak * sin((hour - 6.0) / 12.0 * PI)


## The look at an hour of a timed sky: `day` (the space's daytime look)
## by day, blending through sunset into night. The sun keeps day's noon
## height and direction as its peak; the moon stands opposite it.
static func at_hour(day: Dictionary, hour: float) -> Dictionary:
	hour = fposmod(hour, 24.0)
	var peak: float = maxf(float(day.sun_elevation), 10.0)
	var elevation := sun_elevation_at(hour, peak)
	var sunset := with_colours_of(look(&"sunset"), day)
	var night := look(&"night")
	var out: Dictionary
	if elevation >= DAY_FROM:
		out = day.duplicate()
	elif elevation >= SUNSET_AT:
		out = blend(sunset, day, inverse_lerp(SUNSET_AT, DAY_FROM, elevation))
	elif elevation >= NIGHT_FROM:
		out = blend(night, sunset, inverse_lerp(NIGHT_FROM, SUNSET_AT, elevation))
	else:
		out = night.duplicate()
	var yaw: float = float(day.sun_yaw) + (hour - 12.0) * DEG_PER_HOUR
	out.sun_yaw = yaw
	out.sun_elevation = elevation
	out.moon_yaw = yaw + 180.0
	out.moon_elevation = -elevation
	out.shadows = day.shadows
	out.light_is_moon = elevation < 0.0
	out.hour = hour
	return out


## The sunset key keeps the space's own horizon silhouette colour and ground,
## so a timed sky stays recognisably the same place.
static func with_colours_of(sunset: Dictionary, day: Dictionary) -> Dictionary:
	var out := sunset.duplicate()
	out.ground = (day.ground as Color).lerp(sunset.ground, 0.5)
	out.horizon_color = (day.horizon_color as Color).lerp(sunset.horizon_color, 0.6)
	return out


## Where an hour falls in a day of `cycle_minutes`, started at `hour0` at
## Unix time 0, so every app on the same clock agrees.
static func hour_at(unix_seconds: float, hour0: float, cycle_minutes: float) -> float:
	if cycle_minutes <= 0.0:
		return hour0
	var days := unix_seconds / (cycle_minutes * 60.0)
	return fposmod(hour0 + 24.0 * (days - floorf(days)), 24.0)
