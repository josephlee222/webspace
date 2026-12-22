class_name QualityManager
extends Node
## Keeps the frame rate up on the device it runs on.
##
## - Tier: LOW (phones with under 4 GB RAM or a GPU in WEAK_GPUS), MID
##   (other phones), HIGH (desktop). In a browser one step lower: every
##   draw call goes through the browser's own checks, and it doesn't say
##   which GPU or how much memory there is. It sets mesh LOD bias, shadow
##   distance and the render-scale floor once at start.
## - Thermal headroom (Android 11+): when the forecast says throttling is
##   near (WARM_HEADROOM), the render scale stops at WARM_MAX_SCALE before
##   the phone ever reaches SERIOUS.
## - Render scale: 3D renders at 0.6 to 1.0 of the window size, the 2D UI
##   stays sharp. A one-second window of frame times slower than the target
##   lowers the scale by 0.1. After RAISE_AFTER_S of fast windows it rises
##   by 0.05, and after a drop it waits longer, so it does not see-saw.
## - Frame-rate cap: this node is the only owner of Engine.max_fps. The
##   cap is the lowest of: the person's choice (Settings > Frame rate; phones
##   default to 60, so a 90 or 120 Hz panel doesn't double GPU work and
##   heat), 30 when hot (SERIOUS or worse), 30 with the OS battery saver on,
##   and 30 after IDLE_AFTER_S in a space with no input and nobody moving.
## - The render scale aims at the cap, not the screen's refresh rate,
##   skips hitches over HITCH_MS, and holds still while
##   `active` is off (start page, loading) and for a window after each change.
##
## - Crisp edges: a space that asks for them (environment.edges "crisp",
##   voxel art) gets MSAA where the tier can afford it (CRISP_MSAA).
## - Visibility ranges (glTF extras ws:visible_from / ws:visible_until) are
##   shortened on weaker tiers (TIER_SETTINGS view_range), and so are a
##   streamed space's district rings (rings, via ring_scale()).
##
## Frame times come from _process; tests call push_frame_time() instead.

signal render_scale_changed(scale: float)
signal fps_cap_changed(cap: int)
## setup() applied a tier (start-up or Settings > Graphics).
signal tier_changed(tier: Tier)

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
const SAVER_FPS_CAP := 30
const IDLE_FPS_CAP := 30
const IDLE_AFTER_S := 30.0
## Phones run at most this fast unless the person picks "max".
const PHONE_FPS := 60
## Frames longer than this are loads or hitches, not steady-state speed.
const HITCH_MS := 250.0
## Android thermal headroom at or above this (1.0 = severe throttling) caps
## the render scale at WARM_MAX_SCALE until it falls back below COOL_HEADROOM.
const WARM_HEADROOM := 0.85
const COOL_HEADROOM := 0.7
const WARM_MAX_SCALE := 0.8

## GPU names (RenderingServer.get_video_adapter_name(), lower case) that make
## a phone LOW whatever its RAM: older or entry-level Mali, PowerVR, and
## Adreno 3xx to 5xx and the entry 6xx parts. An entry ending in * matches
## anything that starts there (a family); others must not run on into
## another digit ("mali-g71" is not "mali-g710").
const WEAK_GPUS: Array[String] = [
	"mali-t*", "mali-g31", "mali-g51", "mali-g52", "mali-g71", "mali-g72", "mali-g57 mc1",
	"powervr*", "adreno (tm) 3*", "adreno (tm) 4*", "adreno (tm) 5*",
	"adreno (tm) 610", "adreno (tm) 612", "adreno (tm) 613",
]

## Per tier: render-scale floor, mesh LOD threshold (px), shadow distance
## (m), the factor for authored visibility ranges, and how far traffic
## lanes are drawn (m, 0 for all of them).
const TIER_SETTINGS := {
	Tier.LOW: {"min_scale": 0.6, "lod_px": 4.0, "shadow_m": 40.0, "view_range": 0.6, "traffic_m": 150.0, "rings": 0.7},
	Tier.MID: {"min_scale": 0.7, "lod_px": 2.0, "shadow_m": 80.0, "view_range": 0.8, "traffic_m": 300.0, "rings": 0.85},
	Tier.HIGH: {"min_scale": 0.8, "lod_px": 1.0, "shadow_m": 150.0, "view_range": 1.0, "traffic_m": 0.0, "rings": 1.0},
}
## MSAA per tier for a space with crisp edges. Hard voxel silhouettes
## alias badly; 2x on mid-range phones costs little on tile-based GPUs.
const CRISP_MSAA := {
	Tier.LOW: Viewport.MSAA_DISABLED,
	Tier.MID: Viewport.MSAA_2X,
	Tier.HIGH: Viewport.MSAA_4X,
}

var tier: Tier = Tier.HIGH
var render_scale := MAX_SCALE
## The cap in force (0 = none), the lowest of the reasons below.
var fps_cap := 0
## Off: frame times are ignored and the scale stays where it is.
var adaptive := true
## Off on the start page and while a space loads: no adaptation and no idle
## cap. main.gd sets it.
var active := true:
	set(v):
		if v == active:
			return
		active = v
		reset_window()
		_idle_s = 0.0
		_update_cap()
## Settings > Frame rate: "auto", "30", "60" or "max".
var frame_rate := "auto":
	set(v):
		frame_rate = v
		_update_cap()
## func() -> Thermal.State; tests swap it.
var thermal_source: Callable = Thermal.state
## func() -> float, Android thermal headroom (-1 unknown); tests swap it.
var headroom_source: Callable = Thermal.headroom
## The thermal forecast says throttling is near: scale held at WARM_MAX_SCALE.
var warm := false
## func() -> bool, the OS battery saver; tests swap it.
var power_save_source: Callable = Platform.power_save
## func() -> bool, someone nearby is moving (keeps the full frame rate).
var activity_source: Callable = func() -> bool: return false

var hot := false
var power_save := false
var idle := false
## The person's ceiling (Settings > Render scale, 0.5 to 1.0). Below the
## tier's floor it becomes the floor too, so the scale is fixed there.
var user_max_scale := MAX_SCALE:
	set(value):
		user_max_scale = clampf(value, 0.5, MAX_SCALE)
		_set_scale(clampf(render_scale, min_scale(), max_scale()))
## The viewport to scale; null = this node's viewport.
var target_viewport: Viewport
## The open space wants crisp edges (SpaceEnvironment.edges_changed).
var crisp_edges := false

var _window := PackedFloat32Array()
var _fast_s := 0.0
var _wait_s := RAISE_AFTER_S
var _thermal_left := 0.0
var _idle_s := 0.0
var _base_msaa := -1  # the project's MSAA, read on the first setup()


func _ready() -> void:
	setup(detect_tier())
	_update_cap()


## Settings > Display: graphics quality, frame rate and render scale (the
## app calls this; tests that build a QualityManager alone don't).
func bind_settings() -> void:
	Settings.on(self, UserSettings.GRAPHICS, func(v: Variant) -> void: setup(tier_named(String(v))))
	Settings.on(self, UserSettings.FRAME_RATE, func(v: Variant) -> void: frame_rate = String(v))
	Settings.on(self, UserSettings.RENDER_SCALE, func(v: Variant) -> void: user_max_scale = float(v))


## Applies a tier (start-up, or a settings override later).
func setup(t: Tier) -> void:
	tier = t
	var vp := _viewport()
	if vp:
		vp.mesh_lod_threshold = TIER_SETTINGS[t].lod_px
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	_apply_msaa()
	_set_scale(clampf(render_scale, min_scale(), max_scale()))
	tier_changed.emit(t)


## SpaceEnvironment.edges_changed: MSAA on for crisp-edged spaces, as far
## as the tier allows; back to the tier's own setting otherwise.
func set_crisp_edges(crisp: bool) -> void:
	crisp_edges = crisp
	_apply_msaa()


## The MSAA in force for this tier and space.
## (A Viewport.MSAA value.)
func msaa() -> int:
	var base: int = _base_msaa if tier == Tier.HIGH and _base_msaa >= 0 else Viewport.MSAA_DISABLED
	return maxi(base, CRISP_MSAA[tier]) if crisp_edges else base


func _apply_msaa() -> void:
	var vp := _viewport()
	if vp == null:
		return
	if _base_msaa < 0:
		_base_msaa = vp.msaa_3d
	vp.msaa_3d = msaa()


## The tier for a device: desktops HIGH; phones LOW with under 4 GB RAM or
## a weak GPU, else MID. In a browser: computers MID, phones LOW.
static func detect_tier(mobile := Platform.is_mobile(), ram := _ram_bytes(), gpu := _gpu_name(),
		browser := WebPage.hosted()) -> Tier:
	if browser:
		return Tier.LOW if mobile else Tier.MID
	if not mobile:
		return Tier.HIGH
	if ram > 0 and ram < 4 * 1024 * 1024 * 1024:
		return Tier.LOW
	return Tier.LOW if is_weak_gpu(gpu) else Tier.MID


## True when `name` matches an entry of WEAK_GPUS.
static func is_weak_gpu(name: String) -> bool:
	var n := name.to_lower()
	for w in WEAK_GPUS:
		if w.ends_with("*"):
			if n.contains(w.trim_suffix("*")):
				return true
			continue
		var at := n.find(w)
		while at >= 0:
			var after := at + w.length()
			if after >= n.length() or not n[after].is_valid_int():
				return true
			at = n.find(w, at + 1)
	return false


static func _ram_bytes() -> int:
	return int(OS.get_memory_info().get("physical", 0))


static func _gpu_name() -> String:
	return RenderingServer.get_video_adapter_name() if DisplayServer.get_name() != "headless" else ""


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
	return maxf(min_scale(), minf(user_max_scale, WARM_MAX_SCALE)) if warm else user_max_scale


## Shadow distance, visibility ranges and similar per-scene settings, for a
## new space or chunk.
func apply_to_scene(root: Node) -> void:
	var shadow_m: float = TIER_SETTINGS[tier].shadow_m
	for light: DirectionalLight3D in root.find_children("*", "DirectionalLight3D", true, false):
		light.directional_shadow_max_distance = minf(light.directional_shadow_max_distance, shadow_m)
	var view_range: float = TIER_SETTINGS[tier].view_range
	var traffic_m: float = TIER_SETTINGS[tier].traffic_m
	for geometry: GeometryInstance3D in root.find_children("*", "GeometryInstance3D", true, false):
		if geometry.has_meta(WsVisibilityExtension.META):
			WsVisibilityExtension.apply_range(geometry, view_range)
		elif geometry.has_meta(TrafficLane.META):
			TrafficLane.apply_distance(geometry, traffic_m)


## How far a streamed space's district rings reach on this tier, as a
## share of the radii the space asks for (ChunkStreamer.tier_scale).
func ring_scale() -> float:
	return TIER_SETTINGS[tier].rings


## Frame time the device should hit, in ms: the cap's, or the screen's
## when uncapped.
func target_ms() -> float:
	var hz := float(fps_cap) if fps_cap > 0 else DisplayServer.screen_get_refresh_rate()
	if hz <= 0.0:
		hz = 60.0
	return 1000.0 / minf(hz, 120.0)


## The person's cap in fps (0 = none) for a Settings > Frame rate value.
static func user_cap(choice: String, mobile := Platform.is_mobile()) -> int:
	match choice:
		"30":
			return 30
		"60":
			return 60
		"max":
			return 0
	return PHONE_FPS if mobile else 0


## Forgets the frame times so far (a new space, a cap change).
func reset_window() -> void:
	_window.clear()
	_fast_s = 0.0


func _process(delta: float) -> void:
	_thermal_left -= delta
	if _thermal_left <= 0.0:
		_thermal_left = THERMAL_POLL_S
		apply_thermal(thermal_source.call())
		apply_headroom(float(headroom_source.call()))
		apply_power_save(bool(power_save_source.call()))
	tick_idle(delta)
	push_frame_time(delta * 1000.0)


## Any input wakes the frame rate up.
func _input(_event: InputEvent) -> void:
	_idle_s = 0.0
	if idle:
		idle = false
		_update_cap()


## Counts idle time in a space (public for tests).
func tick_idle(delta: float) -> void:
	if not active or bool(activity_source.call()):
		_idle_s = 0.0
	else:
		_idle_s += delta
	var now_idle := active and _idle_s >= IDLE_AFTER_S
	if now_idle != idle:
		idle = now_idle
		_update_cap()


func apply_power_save(on: bool) -> void:
	if on != power_save:
		power_save = on
		_update_cap()


func push_frame_time(ms: float) -> void:
	if not adaptive or not active or ms > HITCH_MS:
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


## Thermal forecast (Android 11+, -1 unknown): near throttling the scale
## comes down to WARM_MAX_SCALE at once and stays there until it cools.
func apply_headroom(value: float) -> void:
	if value < 0.0:
		return
	var now_warm := value >= WARM_HEADROOM or (warm and value > COOL_HEADROOM)
	if now_warm == warm:
		return
	warm = now_warm
	_set_scale(clampf(render_scale, min_scale(), max_scale()))


func apply_thermal(state: Thermal.State) -> void:
	if state == Thermal.State.UNKNOWN:
		return
	var now_hot := state >= Thermal.State.SERIOUS
	if now_hot != hot:
		hot = now_hot
		_update_cap()


## Engine.max_fps from every reason to cap, lowest wins.
func _update_cap() -> void:
	var caps: Array[int] = [user_cap(frame_rate)]
	if hot:
		caps.append(HOT_FPS_CAP)
	if power_save:
		caps.append(SAVER_FPS_CAP)
	if idle:
		caps.append(IDLE_FPS_CAP)
	var cap := 0
	for c in caps:
		if c > 0 and (cap == 0 or c < cap):
			cap = c
	if cap == fps_cap:
		return
	fps_cap = cap
	Engine.max_fps = cap
	reset_window()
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
