// A name tag's backing: a dark rounded card that faces the camera and draws
// over the world (no depth test), under its Label3Ds.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, shadows_disabled;

#include "res://runtime/looks/light_space.gdshaderinc"

uniform vec4 color : source_color = vec4(0.06, 0.07, 0.09, 0.7);
uniform vec2 size = vec2(1.0, 0.3);  // metres, before the node's scale
uniform float radius = 0.06;  // metres, before the node's scale
uniform float fade = 1.0;

void vertex() {
	// Billboard at the node's position, keeping its scale (WorldText sizes
	// the tag by scaling it).
	float s = length(MODEL_MATRIX[0].xyz);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	VERTEX.xy *= size * s;
}

void fragment() {
	vec2 p = (UV - 0.5) * size;
	vec2 q = abs(p) - (size * 0.5 - radius);
	float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
	float edge = fwidth(d);
	ALBEDO = color.rgb;
	ALPHA = dark_cover(color.a * fade) * (1.0 - smoothstep(-edge, edge, d));
}
