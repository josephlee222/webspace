class_name SunPass
extends RefCounted
## Keeps a sun with shadows as bright in a browser as in the app.
##
## The Compatibility renderer draws a light that casts shadows in a pass of its
## own, turns that pass into screen colours alone and adds it to the picture.
## Screen colours are not light: half of the light is far more than half of the
## screen value, so sunlight on top of the sky's light came out blinding by day,
## and moonlight too bright by night. balance() gives the sun the light for
## which the sum on the screen is what the two should have made together:
##
##     screen(sky) + screen(sun') = screen(sky + sun)
##
## It is exact for one surface (REFERENCE, turned to the sun by FACING) and close
## for the rest, because the curve is nearly a power of the light.

## How much light the surface it is exact for gives back.
const REFERENCE := 0.5
## How squarely that surface faces the sun (1 = straight at it).
const FACING := 0.75
## Godot's filmic curve (servers/rendering, tonemap: the same on every renderer).
const FILMIC := {a = 0.88, b = 0.6, c = 0.1, d = 0.2, e = 0.01, f = 0.3}

## Tests set it; else whether the running renderer adds lights on the screen.
static var needed := RenderingServer.get_current_rendering_method() == "gl_compatibility"


## Call after `sun` and `env` got the light a space asks for. Changes only the
## sun's colour and energy.
static func balance(sun: DirectionalLight3D, env: Environment) -> void:
	if not needed or sun == null or env == null or not sun.shadow_enabled or sun.light_energy <= 0.0:
		return
	var sky := Color.BLACK
	if env.ambient_light_source == Environment.AMBIENT_SOURCE_COLOR:
		sky = env.ambient_light_color.srgb_to_linear() * env.ambient_light_energy
	var light := sun.light_color.srgb_to_linear() * sun.light_energy
	var out := Color.BLACK
	for i in 3:
		out[i] = added(sky[i], light[i], env)
	var most := maxf(out.r, maxf(out.g, out.b))
	if most <= 0.0:
		return
	sun.light_energy = most
	sun.light_color = Color(out.r / most, out.g / most, out.b / most).linear_to_srgb()


## The light to draw on its own for `light` to look right on top of `sky` (one
## channel, linear).
static func added(sky: float, light: float, env: Environment) -> float:
	var filmic := env.tonemap_mode == Environment.TONE_MAPPER_FILMIC
	var k := env.tonemap_exposure * REFERENCE
	var white := _filmic(env.tonemap_white) if filmic else 1.0
	var target := _screen(k * (sky + light * FACING), filmic, white) - _screen(k * sky, filmic, white)
	var low := 0.0
	var high := light * FACING  # never more than it was: the curve only flattens
	for i in 20:
		var middle := (low + high) * 0.5
		if _screen(k * middle, filmic, white) < target:
			low = middle
		else:
			high = middle
	return high / FACING


static func _screen(light: float, filmic: bool, white: float) -> float:
	var v := _filmic(light) / white if filmic else light
	return Color(minf(v, 1.0), 0.0, 0.0).linear_to_srgb().r


static func _filmic(x: float) -> float:
	return (x * (FILMIC.a * x + FILMIC.c * FILMIC.b) + FILMIC.d * FILMIC.e) \
		/ (x * (FILMIC.a * x + FILMIC.b) + FILMIC.d * FILMIC.f) - FILMIC.e / FILMIC.f
