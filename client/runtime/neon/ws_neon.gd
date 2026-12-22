class_name WsNeon
extends RefCounted
## Neon materials (0.4.0 M20-A): the voxel kit's neon glow, holograms and
## voxels lit by baked neon spill (wsd's voxbuild/neon.go). A glTF material
## is one of them when it carries
##
##     "extensions": {"WS_material": {"kind": "neon" | "holo",
##                    "strength": "TEXCOORD_1",
##                    "anims": [{"kind": "blink", "speed": 1.5, "phase": 0}]}}
##
## or {"kind": "voxel", "light": "TEXCOORD_1"}. WsMaterialExtension swaps
## it for a ShaderMaterial on neon.gdshader, holo.gdshader or
## voxel_lit.gdshader, keeping the glTF material's colour and texture.
## Apps from before 0.4.0 keep the glTF material: plain glow, no spill.

const NEON_SHADER := preload("res://runtime/neon/neon.gdshader")
const HOLO_SHADER := preload("res://runtime/neon/holo.gdshader")
const VOXEL_SHADER := preload("res://runtime/neon/voxel_lit.gdshader")
const KINDS := ["neon", "holo", "voxel"]
## Animation kinds as the shader numbers them (neon_anim.gdshaderinc).
const ANIMS := {"blink": 1, "pulse": 2, "scroll": 3, "flicker": 4}
## Hz; blink and flicker stay at or under 3 flashes a second.
const MAX_SPEED := {
	"blink": Contract.MAX_NEON_FLASH, "pulse": Contract.MAX_NEON_SPEED,
	"scroll": Contract.MAX_NEON_SPEED, "flicker": Contract.MAX_NEON_FLASH,
}
## Global uniform (project.godot [shader_globals]): 0 holds every sign
## steady (Reduce motion).
const MOTION_GLOBAL := &"ws_motion"


## The neon settings of a glTF material dictionary, or {} when it is not
## neon: {"kind": String, "anims": PackedVector4Array (16 rows)}.
static func settings_of(material_json: Dictionary) -> Dictionary:
	var ext = material_json.get("extensions", {})
	var ws = ext.get("WS_material", {}) if ext is Dictionary else {}
	if not ws is Dictionary or not ws.get("kind") in KINDS:
		return {}
	var kind: String = ws.get("kind")
	if kind == "voxel":
		return {"kind": kind} if ws.get("light") == "TEXCOORD_1" else {}
	if ws.get("strength") != "TEXCOORD_1":
		return {}
	return {"kind": kind, "anims": anim_table(ws.get("anims", []))}


## The shader's table: row 0 still, then each valid entry (kind, speed,
## phase); a bad entry stays still rather than failing the space.
static func anim_table(rows: Variant) -> PackedVector4Array:
	var out := PackedVector4Array()
	out.resize(Contract.MAX_NEON_ANIMS + 1)
	if not rows is Array:
		return out
	for i in mini(rows.size(), Contract.MAX_NEON_ANIMS):
		var row = rows[i]
		if not row is Dictionary or not ANIMS.has(row.get("kind")):
			continue
		var kind: String = row.kind
		var speed := clampf(_number(row.get("speed"), 1.0), 0.0, MAX_SPEED[kind])
		out[i + 1] = Vector4(ANIMS[kind], speed, fposmod(_number(row.get("phase"), 0.0), 1.0), 0.0)
	return out


## A neon, hologram or lit voxel material in place of `source` (the
## material Godot made from the glTF), keeping its colour and texture.
static func material(source: Material, settings: Dictionary) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	var kind: String = settings.get("kind", "neon")
	m.shader = {"neon": NEON_SHADER, "holo": HOLO_SHADER, "voxel": VOXEL_SHADER}[kind]
	if source is BaseMaterial3D:
		var b := source as BaseMaterial3D
		m.set_shader_parameter(&"base_color", b.albedo_color)
		if kind != "holo":
			m.set_shader_parameter(&"roughness", b.roughness)
			if b.albedo_texture:
				m.set_shader_parameter(&"grain", b.albedo_texture)
			m.set_shader_parameter(&"uv_scale", Vector2(b.uv1_scale.x, b.uv1_scale.y))
			m.set_shader_parameter(&"uv_offset", Vector2(b.uv1_offset.x, b.uv1_offset.y))
		if kind == "voxel":
			m.set_shader_parameter(&"metallic", b.metallic)
	if kind != "voxel":
		m.set_shader_parameter(&"anims", settings.get("anims", anim_table([])))
	m.resource_name = source.resource_name if source else kind
	m.set_meta(&"ws_neon", kind)
	return m


## Signs animate (true), or hold steady for Reduce motion (false).
static func set_motion(on: bool) -> void:
	RenderingServer.global_shader_parameter_set(MOTION_GLOBAL, 1.0 if on else 0.0)


static func _number(v: Variant, fallback: float) -> float:
	return float(v) if (v is float or v is int) else fallback
