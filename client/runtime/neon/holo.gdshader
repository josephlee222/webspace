// Holograms: WS_material kind "holo", neon colours with "holo": true.
// See-through light that adds to what is behind it, with moving scan lines and
// brighter edges. Apps without it draw the mesh as half see-through glow.
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled;

#include "res://runtime/looks/light_space.gdshaderinc"
#include "res://runtime/neon/neon_anim.gdshaderinc"

uniform vec4 base_color : source_color = vec4(1.0, 1.0, 1.0, 0.5);
uniform float glow = 1.0;
// Scan lines per metre, and how fast they climb (m/s).
uniform float lines_per_metre = 12.0;
uniform float climb = 0.6;

varying float v_strength;
varying flat float v_slot;
varying vec3 v_world;

void vertex() {
	v_strength = UV2.x;
	v_slot = UV2.y;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float t = TIME * ws_motion;
	float scan = 0.65 + 0.35 * sin(6.2831853 * (v_world.y - t * climb) * lines_per_metre);
	float edge = pow(1.0 - abs(dot(NORMAL, VIEW)), 2.0);
	float level = neon_level(v_slot, v_world, TIME);
	ALBEDO = light_out(COLOR.rgb * light_in(base_color.rgb) * v_strength * glow * level);
	ALPHA = clamp(base_color.a * scan + edge * 0.5, 0.0, 1.0);
}
