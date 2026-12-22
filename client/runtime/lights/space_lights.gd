class_name SpaceLights
extends Node
## A space's lamps: every point and spot light of the space and its streamed
## chunks, animated in one _process call.
##
## Lights come from glTF KHR_lights_punctual (the voxel kit writes them, so
## does Blender). Node extras tune them:
##
##     "ws:flicker": 0.4      wobble like a flame (0 to 1)
##     "ws:pulse": 3.0        breathe, seconds a breath
##     "ws:night_only": true  only after dusk (SpaceEnvironment.darkness)
##     "ws:shadow": true      a spot that casts shadows (High quality only)
##
## Quality decides how many are lit: the nearest 8 on Low, 16 on Medium,
## all on High, each fading out with distance (Godot's own distance fade).
## Bloom (the Environment's glow) is on from Medium when a space has lights,
## and High shadows the nearest Contract.MAX_SHADOWED_LIGHTS spots that ask for it.
##
## Space logic switches lamps through set_override(): a lamp switched off by
## the room stays dark; one switched on behaves as the scene says (a night-only
## lamp still waits for dusk). Colour and energy can change too.

signal changed

enum Tier { LOW, MID, HIGH }

## glTF intensity is candela; Godot copies it into energy unchanged.
const CANDELA_PER_ENERGY := 4.0 * PI
## Per tier: lights kept (-1 = all), fade-out start and length (m),
## shadowed spots.
const TIERS := {
	Tier.LOW: {"keep": 8, "fade_from": 18.0, "fade_length": 6.0, "shadows": 0},
	Tier.MID: {"keep": 16, "fade_from": 30.0, "fade_length": 8.0, "shadows": 0},
	Tier.HIGH: {"keep": -1, "fade_from": 50.0, "fade_length": 10.0, "shadows": 2},
}
## Seconds between choosing which lights are lit (they fade, so a late
## choice never pops).
const PICK_EVERY := 0.25
## A night-only lamp is off below this darkness.
const NIGHT_FROM := 0.05
const META := &"ws_light"

class Lamp:
	var light: Light3D
	var energy := 1.0
	var flicker := 0.0
	var pulse := 0.0
	var night_only := false
	var shadow := false
	var phase := 0.0
	## Switched off by space logic.
	var off := false
	## The scene's own energy and colour, for when logic lets go.
	var scene_energy := 1.0
	var scene_color := Color.WHITE


var tier: Tier = Tier.HIGH
## SpaceEnvironment.darkness (0 day, 1 night).
var darkness := 0.0
var environment: SpaceEnvironment
## The camera lights are chosen around (default: the viewport's).
var camera: Camera3D
var lamps: Array[Lamp] = []

var _time := 0.0
var _pick_left := 0.0


func _ready() -> void:
	set_process(false)


## Takes the lights of a loaded scene (the space root or a chunk).
func add(root: Node) -> void:
	var added := false
	for node in root.find_children("*", "Light3D", true, false):
		if node is DirectionalLight3D or node.has_meta(META):
			continue
		var light := node as Light3D
		light.set_meta(META, true)
		var lamp := Lamp.new()
		lamp.light = light
		lamp.energy = light.light_energy / CANDELA_PER_ENERGY
		lamp.scene_energy = lamp.energy
		lamp.scene_color = light.light_color
		var extras = light.get_meta("extras", {})
		if extras is Dictionary:
			lamp.flicker = clampf(_number(extras.get("ws:flicker")), 0.0, 1.0)
			lamp.pulse = clampf(_number(extras.get("ws:pulse")), 0.0, 60.0)
			lamp.night_only = extras.get("ws:night_only") == true
			lamp.shadow = extras.get("ws:shadow") == true and light is SpotLight3D
		lamp.phase = float(absi(hash(String(light.name))) % 1000) / 1000.0 * TAU
		light.light_energy = lamp.energy
		light.shadow_enabled = false
		light.distance_fade_enabled = true
		lamps.append(lamp)
		added = true
	if added:
		root.tree_exiting.connect(_forget_freed, CONNECT_ONE_SHOT | CONNECT_DEFERRED)
		_apply_tier()
		changed.emit()


## The space closed.
func clear() -> void:
	lamps.clear()
	set_process(false)
	_bloom()
	changed.emit()


## QualityManager.tier_changed.
func set_quality(quality: int) -> void:
	tier = quality as Tier
	_apply_tier()


## SpaceEnvironment.darkness_changed.
func set_darkness(amount: float) -> void:
	darkness = amount
	_pick_left = 0.0


## Space logic: switches `light` off, or on as the scene says, with a
## colour (null: the scene's) and an energy (below 0: the scene's).
## Returns false for a light that is not one of the space's lamps.
func set_override(light: Light3D, on: bool, color: Variant = null, energy := -1.0) -> bool:
	var lamp := _lamp_of(light)
	if lamp == null:
		return false
	lamp.off = not on
	lamp.energy = energy if energy >= 0.0 else lamp.scene_energy
	light.light_color = color if color is Color else lamp.scene_color
	_pick_left = 0.0
	return true


## Lets every lamp go back to what the scene says (the room left).
func clear_overrides() -> void:
	for lamp in lamps:
		if is_instance_valid(lamp.light):
			lamp.off = false
			lamp.energy = lamp.scene_energy
			lamp.light.light_color = lamp.scene_color
	_pick_left = 0.0


func _lamp_of(light: Light3D) -> Lamp:
	for lamp in lamps:
		if lamp.light == light:
			return lamp
	return null


## Lights lit now (tests, the debug menu).
func lit() -> int:
	var n := 0
	for lamp in lamps:
		n += 1 if lamp.light.visible else 0
	return n


func _apply_tier() -> void:
	var t: Dictionary = TIERS[tier]
	for lamp in lamps:
		lamp.light.distance_fade_begin = t.fade_from
		lamp.light.distance_fade_length = t.fade_length
		lamp.light.distance_fade_shadow = t.fade_from * 0.5
	_pick_left = 0.0
	set_process(not lamps.is_empty())
	_bloom()


func _bloom() -> void:
	if environment:
		environment.set_bloom(tier != Tier.LOW and not lamps.is_empty())


func _process(delta: float) -> void:
	_time += delta
	_pick_left -= delta
	if _pick_left <= 0.0:
		_pick_left = PICK_EVERY
		_pick()
	for lamp in lamps:
		if lamp.light.visible:
			lamp.light.light_energy = lamp.energy * _strength(lamp)


## How bright a lamp is now, 0 to about 1.
func _strength(lamp: Lamp) -> float:
	var k := 1.0
	if lamp.night_only:
		k *= smoothstep(NIGHT_FROM, 0.6, darkness)
	if lamp.pulse > 0.0:
		k *= 0.65 + 0.35 * sin(_time * TAU / lamp.pulse + lamp.phase)
	if lamp.flicker > 0.0:
		var wobble := sin(_time * 13.0 + lamp.phase) * 0.5 + sin(_time * 29.7 + lamp.phase * 2.0) * 0.3 \
				+ sin(_time * 47.3 + lamp.phase * 3.0) * 0.2
		k *= 1.0 - lamp.flicker * 0.35 * (wobble * 0.5 + 0.5)
	return k


## Lights the nearest lamps the tier keeps; shadows on the nearest spots
## that ask for them.
func _pick() -> void:
	var cam := camera if camera else get_viewport().get_camera_3d()
	var eye := cam.global_position if cam and cam.is_inside_tree() else Vector3.ZERO
	var order: Array = []
	for i in lamps.size():
		var lamp := lamps[i]
		if not is_instance_valid(lamp.light):
			continue
		if lamp.off or (lamp.night_only and darkness < NIGHT_FROM):
			lamp.light.visible = false
			lamp.light.shadow_enabled = false
			continue
		order.append([eye.distance_squared_to(lamp.light.global_position) if lamp.light.is_inside_tree() else INF, i])
	order.sort()
	var t: Dictionary = TIERS[tier]
	var keep: int = t.keep if t.keep >= 0 else order.size()
	# Browsers add a lamp with shadows on the screen, far too bright (SunPass),
	# and draw everything near it once more.
	var shadows: int = 0 if SunPass.needed else mini(t.shadows, Contract.MAX_SHADOWED_LIGHTS)
	for rank in order.size():
		var lamp := lamps[order[rank][1]]
		lamp.light.visible = rank < keep
		var shadowed := lamp.shadow and lamp.light.visible and shadows > 0
		if shadowed:
			shadows -= 1
		lamp.light.shadow_enabled = shadowed


func _forget_freed() -> void:
	var kept: Array[Lamp] = []
	for lamp in lamps:
		if is_instance_valid(lamp.light) and lamp.light.is_inside_tree():
			kept.append(lamp)
	lamps = kept
	set_process(not lamps.is_empty())
	_bloom()
	changed.emit()


static func _number(v: Variant) -> float:
	return float(v) if (v is float or v is int) else 0.0
