// Neon glow: WsNeon makes one per glTF material with WS_material kind "neon"
// (the voxel kit's neon colours, voxbuild/neon.go). A cube glows in its own
// colour (COLOR_0) at its colour's strength (TEXCOORD_1.x), animated by its
// row of the table (TEXCOORD_1.y). Apps without this shader draw the same mesh
// as plain warm glow.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

#include "res://runtime/looks/light_space.gdshaderinc"
#include "res://runtime/neon/neon_anim.gdshaderinc"

uniform sampler2D grain : source_color, filter_nearest_mipmap, repeat_enable, hint_default_white;
uniform vec4 base_color : source_color = vec4(1.0);
// The glTF texture transform (KHR_texture_transform), if any.
uniform vec2 uv_scale = vec2(1.0);
uniform vec2 uv_offset = vec2(0.0);
uniform float roughness = 0.6;
// Emission per unit of strength (linear light; bloom does the rest).
uniform float glow = 1.0;

varying float v_strength;
varying flat float v_slot;
varying vec3 v_world;

void vertex() {
	v_strength = UV2.x;
	v_slot = UV2.y;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 c = COLOR.rgb * light_in(base_color.rgb);
	ALBEDO = light_out(c * light_in(texture(grain, UV * uv_scale + uv_offset).rgb));
	ROUGHNESS = roughness;
	EMISSION = light_out(c * v_strength * glow * neon_level(v_slot, v_world, TIME));
}
