shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;
// The editor's grid plane (0.4.0 M23-B): a faint line every cube, a
// stronger one every 4, fading out round the camera's focus.

uniform float cell = 0.25;
uniform vec4 line_color : source_color = vec4(1.0, 1.0, 1.0, 0.22);
uniform vec2 focus = vec2(0.0);
uniform float fade = 24.0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float lines(vec2 p, float step) {
	vec2 g = abs(fract(p / step - 0.5) - 0.5) / fwidth(p / step);
	return 1.0 - min(min(g.x, g.y), 1.0);
}

void fragment() {
	float minor = lines(world_pos.xz, cell);
	float major = lines(world_pos.xz, cell * 4.0);
	float d = length(world_pos.xz - focus) / fade;
	float a = max(minor * 0.5, major) * line_color.a * clamp(1.0 - d * d, 0.0, 1.0);
	ALBEDO = line_color.rgb;
	ALPHA = a;
}
