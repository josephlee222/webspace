class_name QualityManager
extends Node
## Keeps the frame rate up on the device it runs on (plan M5.5, M5.9).
##
## - Tier: LOW (phones with under 4 GB RAM), MID (other phones), HIGH
##   (desktop). It sets mesh LOD bias, shadow distance and the render-scale
##   floor once at start.
## - Render scale: 3D renders at 0.6 to 1.0 of the window size, the 2D UI
##   stays sharp. A one-second window of frame times slower than the target
##   lowers the scale by 0.1. After RAISE_AFTER_S of fast windows it rises
##   by 0.05, and after a drop it waits longer, so it does not see-saw.
## - Heat: when the OS reports SERIOUS or worse, frames are capped at 30 fps
##   until it is back to FAIR or better.
##
## Frame times come from _process; tests call push_frame_time() instead.

signal render_scale_changed(scale: float)
signal fps_cap_changed(cap: int)

enum Tier { LOW, MID, HIGH }

const MAX_SCALE := 1.0
const STEP_DOWN := 0.1
const STEP_UP := 0.05
const WINDOW_FRAMES := 30
## A window counts as slow when its average is 10% over the target.
const SLOW_FACTOR := 1.1
## A window counts as fast when its average is within 3% of the target.
const FAST_FACTOR := 1.03
const RAISE_AFTER_S := 4.0
const RAISE_AFTER_DROP_S := 12.0
const THERMAL_POLL_S := 5.0
const HOT_FPS_CAP := 30

## Per tier: render-scale floor, mesh LOD threshold (px), shadow distance (m).
const TIER_SETTINGS := {
	Tier.LOW: {"min_scale": 0.6, "lod_px": 4.0, "shadow_m": 40.0},
	Tier.MID: {"min_scale": 0.7, "lod_px": 2.0, "shadow_m": 80.0},
	Tier.HIGH: {"min_scale": 0.8, "lod_px": 1.0, "shadow_m": 150.0},
}

var tier: Tier = Tier.HIGH
var render_scale := MAX_SCALE
var fps_cap := 0
## Off: frame times are ignored and the scale stays where it is.
var adaptive := true
## func() -> Thermal.State; tests swap it.
var thermal_source: Callable = Thermal.state
## The person's ceiling (Settings > Render scale, 0.5 to 1.0). Below the
## tier's floor it becomes the floor too, so the scale is fixed there.
var user_max_scale := MAX_SCALE:
	set(value):
		user_max_scale = clampf(value, 0.5, MAX_SCALE)
		_set_scale(clampf(render_scale, min_scale(), max_scale()))
## The viewport to scale; null = this node's viewport.
var target_viewport: Viewport

var _window := PackedFloat32Array()
var _fast_s := 0.0
var _wait_s := RAISE_AFTER_S
var _thermal_left := 0.0


func _ready() -> void:
	setup(detect_tier())


## Applies a tier (start-up, or a settings override later).
func setup(t: Tier) -> void:
	tier = t
	var vp := _viewport()
	if vp:
		vp.mesh_lod_threshold = TIER_SETTINGS[t].lod_px
		vp.msaa_3d = Viewport.MSAA_DISABLED if t != Tier.HIGH else vp.msaa_3d
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	_set_scale(clampf(render_scale, min_scale(), max_scale()))


static func detect_tier() -> Tier:
	if not Platform.is_mobile():
		return Tier.HIGH
	var ram: int = OS.get_memory_info().get("physical", 0)
	return Tier.LOW if ram > 0 and ram < 4 * 1024 * 1024 * 1024 else Tier.MID


## Tier from a settings value: "low", "medium", "high", or "auto" (detect).
static func tier_named(name: String) -> Tier:
	match name:
		"low":
			return Tier.LOW
		"medium":
			return Tier.MID
		"high":
			return Tier.HIGH
	return detect_tier()


func min_scale() -> float:
	return minf(TIER_SETTINGS[tier].min_scale, user_max_scale)


func max_scale() -> float:
	return user_max_scale


## Shadow distance and similar per-scene settings, for a new space or chunk.
func apply_to_scene(root: Node) -> void:
	var shadow_m: float = TIER_SETTINGS[tier].shadow_m
	for light: DirectionalLight3D in root.find_children("*", "DirectionalLight3D", true, false):
		light.directional_shadow_max_distance = minf(light.directional_shadow_max_distance, shadow_m)


## Frame time the device should hit, in ms.
func target_ms() -> float:
	var hz := float(fps_cap) if fps_cap > 0 else DisplayServer.screen_get_refresh_rate()
	if hz <= 0.0:
		hz = 60.0
	return 1000.0 / minf(hz, 120.0)


func _process(delta: float) -> void:
	_thermal_left -= delta
	if _thermal_left <= 0.0:
		_thermal_left = THERMAL_POLL_S
		apply_thermal(thermal_source.call())
	push_frame_time(delta * 1000.0)


func push_frame_time(ms: float) -> void:
	if not adaptive:
		return
	_window.append(ms)
	if _window.size() < WINDOW_FRAMES:
		return
	var total := 0.0
	for v in _window:
		total += v
	var avg := total / _window.size()
	_window.clear()
	var target := target_ms()
	if avg > target * SLOW_FACTOR:
		_fast_s = 0.0
		_wait_s = RAISE_AFTER_DROP_S
		_set_scale(maxf(min_scale(), render_scale - STEP_DOWN))
	elif avg <= target * FAST_FACTOR:
		_fast_s += total / 1000.0
		if _fast_s >= _wait_s and render_scale < max_scale():
			_fast_s = 0.0
			_wait_s = RAISE_AFTER_S
			_set_scale(minf(max_scale(), render_scale + STEP_UP))
	else:
		_fast_s = 0.0


func apply_thermal(state: Thermal.State) -> void:
	var cap := fps_cap
	if state >= Thermal.State.SERIOUS:
		cap = HOT_FPS_CAP
	elif state != Thermal.State.UNKNOWN:
		cap = 0
	if cap == fps_cap:
		return
	fps_cap = cap
	Engine.max_fps = cap
	_window.clear()
	_fast_s = 0.0
	fps_cap_changed.emit(cap)


func _set_scale(s: float) -> void:
	s = snappedf(s, 0.01)
	var vp := _viewport()
	if vp:
		vp.scaling_3d_scale = s
	if is_equal_approx(s, render_scale):
		return
	render_scale = s
	render_scale_changed.emit(s)


func _viewport() -> Viewport:
	if target_viewport:
		return target_viewport
	return get_viewport() if is_inside_tree() else null
