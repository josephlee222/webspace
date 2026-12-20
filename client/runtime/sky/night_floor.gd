class_name NightFloor
extends RefCounted
## How dark a night may get, per renderer (v0.4.0 R.28, review U6). The
## same sky reads very differently on each: Forward+ (desktop) has the
## glow and the light it was tuned on, while the Mobile renderer (Android,
## iPhone) and Compatibility (web, old GPUs) draw the night half of a day
## nearly black, so lamps, signs and paths stop reading. A sky's ambient
## light never goes under `ambient` (energy times the colour's luminance)
## and the exposure rises towards `exposure` as night falls. Day is never
## touched.

const FLOORS := {
	"forward_plus": {"ambient": 0.0, "exposure": 1.0},
	"mobile": {"ambient": 0.16, "exposure": 1.25},
	"gl_compatibility": {"ambient": 0.16, "exposure": 1.25},
}
## The most a floor may raise the ambient energy.
const MAX_AMBIENT := 2.0

## Tests and the debug menu pick a renderer; "" = the running one.
static var renderer := ""


## The floor for `method` ("" = the running renderer).
static func for_renderer(method := "") -> Dictionary:
	if method == "":
		method = renderer if renderer != "" else RenderingServer.get_current_rendering_method()
	return FLOORS.get(method, FLOORS.forward_plus)


## The ambient energy to use for `energy` of `color` with `floor` (the
## ambient light it may not go under).
static func ambient(energy: float, color: Color, floor: float) -> float:
	var lum := color.get_luminance()
	if floor <= 0.0 or lum <= 0.001 or energy * lum >= floor:
		return energy
	return minf(floor / lum, MAX_AMBIENT)


## The exposure at `darkness` (0 day, 1 night) with this floor.
static func exposure(darkness: float, floor: Dictionary) -> float:
	return lerpf(1.0, float(floor.exposure), clampf(darkness, 0.0, 1.0))
