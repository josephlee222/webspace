class_name WsWater
extends RefCounted
## Water materials (v0.2 M8.8): one ShaderMaterial on water.gdshader per
## glTF water material, sharing two small scrolling normal maps.
##
## A glTF material is water when it carries
##
##     "extensions": {"WS_material": {"kind": "water",
##                    "flow": "TEXCOORD_0", "shore": "TEXCOORD_1"}}
##
## (the voxel kit writes this: flow in metres a second in TEXCOORD_0, shore
## foam in TEXCOORD_1.x), or, from Blender, material extras
## {"ws:kind": "water", "ws:flow": [x, z]} (one flow for the whole surface,
## no foam). Its base colour and alpha stay the water's colour.

const SHADER := preload("res://runtime/water/water.gdshader")
const KEY_KIND := "ws:kind"
const KEY_FLOW := "ws:flow"
## Flow faster than this (m/s) is clamped: a typo should not blur the water.
const MAX_FLOW := 10.0
## Normal map size: small, so it costs nothing to sample twice per pixel.
const NORMAL_SIZE := 64
## Global uniforms the shader reads (project.godot [shader_globals]).
const SKY_GLOBAL := &"ws_water_sky"
const CRISP_GLOBAL := &"ws_crisp"

static var _normals: Array[Texture2D] = []
static var _mutex := Mutex.new()


## The water settings of a glTF material dictionary, or {} when it is not
## water: {"flow": Vector2, "vertex_flow": bool, "vertex_shore": bool}.
static func settings_of(material_json: Dictionary) -> Dictionary:
	var ext = material_json.get("extensions", {})
	var ws = ext.get("WS_material", {}) if ext is Dictionary else {}
	if ws is Dictionary and ws.get("kind") == "water":
		return {
			"flow": Vector2.ZERO,
			"vertex_flow": ws.get("flow") == "TEXCOORD_0",
			"vertex_shore": ws.get("shore") == "TEXCOORD_1",
		}
	var extras = material_json.get("extras", {})
	if extras is Dictionary and extras.get(KEY_KIND) == "water":
		return {"flow": _flow(extras.get(KEY_FLOW)), "vertex_flow": false, "vertex_shore": false}
	return {}


## A water material in place of `source` (the material Godot made from the
## glTF), keeping its colour.
static func material(source: Material, settings: Dictionary) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SHADER
	var normals := normal_maps()
	m.set_shader_parameter(&"normal_a", normals[0])
	m.set_shader_parameter(&"normal_b", normals[1])
	var base := Color(0.55, 0.78, 0.9, 0.72)
	var vertex_color := true
	if source is BaseMaterial3D:
		base = (source as BaseMaterial3D).albedo_color
		vertex_color = (source as BaseMaterial3D).vertex_color_use_as_albedo
	m.set_shader_parameter(&"base_color", base)
	m.set_shader_parameter(&"use_vertex_color", vertex_color)
	m.set_shader_parameter(&"vertex_flow", settings.get("vertex_flow", false))
	m.set_shader_parameter(&"vertex_shore", settings.get("vertex_shore", false))
	m.set_shader_parameter(&"flow", settings.get("flow", Vector2.ZERO))
	m.resource_name = source.resource_name if source else "water"
	m.set_meta(&"ws_water", true)
	return m


## The two shared normal maps (made once, on any thread).
static func normal_maps() -> Array[Texture2D]:
	_mutex.lock()
	if _normals.is_empty():
		for seed in [11, 29]:
			var noise := FastNoiseLite.new()
			noise.seed = seed
			noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
			noise.frequency = 0.06 if seed == 11 else 0.09
			noise.fractal_octaves = 2
			var tex := NoiseTexture2D.new()
			tex.width = NORMAL_SIZE
			tex.height = NORMAL_SIZE
			tex.seamless = true
			tex.as_normal_map = true
			tex.bump_strength = 6.0
			tex.noise = noise
			_normals.append(tex)
	var out := _normals.duplicate()
	_mutex.unlock()
	return out


## Ripples step by whole texels when the space has crisp edges.
static func set_crisp(crisp: bool) -> void:
	RenderingServer.global_shader_parameter_set(CRISP_GLOBAL, 1.0 if crisp else 0.0)


## The sky colour water shows at grazing angles; `amount` 0 turns the shine
## off (Low quality).
static func set_sky(color: Color, amount: float) -> void:
	RenderingServer.global_shader_parameter_set(SKY_GLOBAL, Color(color.r, color.g, color.b, clampf(amount, 0.0, 1.0)))


static func _flow(v: Variant) -> Vector2:
	if v is Array and v.size() == 2 and (v[0] is float or v[0] is int) and (v[1] is float or v[1] is int):
		return Vector2(v[0], v[1]).limit_length(MAX_FLOW)
	return Vector2.ZERO
