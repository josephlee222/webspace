shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;
// The ghost cube and shape preview: a see-through fill with solid edges `edge`
// metres wide. A round shape (a drum one metre across) has edges round its top
// and bottom only.

uniform vec4 color : source_color = vec4(0.36, 0.62, 1.0, 1.0);
uniform vec3 size = vec3(1.0);
uniform float edge = 0.03;
uniform float fill = 0.16;
uniform bool round_shape = false;

varying vec3 local;

void vertex() {
	local = VERTEX;
}

void fragment() {
	vec3 d = (vec3(0.5) - abs(local)) * size;
	float near_x = step(d.x, edge);
	float near_y = step(d.y, edge);
	float near_z = step(d.z, edge);
	float on_edge = step(2.0, near_x + near_y + near_z);
	if (round_shape) {
		on_edge = near_y * step((0.5 - length(local.xz)) * min(size.x, size.z), edge);
	}
	ALBEDO = color.rgb;
	ALPHA = mix(fill, 1.0, on_edge) * color.a;
}
