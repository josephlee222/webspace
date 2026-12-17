// A ripple ring where an avatar wades (SpaceWater, v0.2 M8.9): grows and
// fades over its life. One material per pooled ring.
shader_type spatial;
render_mode blend_mix, unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform float age = 0.0; // 0 new, 1 gone
uniform vec3 ring_color : source_color = vec3(0.92, 0.97, 1.0);

void fragment() {
	float d = length(UV - 0.5) * 2.0;
	float radius = mix(0.25, 0.95, age);
	float ring = 1.0 - smoothstep(0.0, 0.09, abs(d - radius));
	ALBEDO = ring_color;
	ALPHA = ring * (1.0 - age) * 0.7;
}
