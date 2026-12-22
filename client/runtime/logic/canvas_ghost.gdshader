// A blueprint's outline over a build canvas: see-through cubes, bright along
// their edges, gently breathing (still when the visitor asks for less motion:
// ws_motion 0). Unshaded, so it reads the same at night and on every renderer.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled, fog_disabled;

#include "res://runtime/looks/light_space.gdshaderinc"

global uniform float ws_motion;

varying vec3 local;
varying vec4 tint;

void vertex() {
	local = VERTEX;
	tint = COLOR;
}

void fragment() {
	// 1 on a face, so two components near 1 mark an edge.
	vec3 a = abs(local) * 2.0;
	float hi = max(max(a.x, a.y), a.z);
	float lo = min(min(a.x, a.y), a.z);
	float mid = a.x + a.y + a.z - hi - lo;
	float edge = smoothstep(0.8, 0.95, mid);
	float breathe = 0.85 + 0.15 * sin(TIME * 2.5 * ws_motion);
	ALBEDO = light_out(tint.rgb);
	ALPHA = clamp(tint.a * mix(0.16, 1.0, edge) * breathe, 0.0, 1.0);
}
