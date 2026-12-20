// A speech bubble's panel (v0.3 M17.10): a rounded card that always faces
// the camera, drawn under its Label3D.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform vec4 color : source_color = vec4(1.0, 1.0, 0.96, 0.92);
uniform vec2 size = vec2(1.0, 0.4);  // metres, before the node's scale
uniform float radius = 0.08;  // metres, before the node's scale
uniform float fade = 1.0;

void vertex() {
	// Billboard at the node's position, keeping its scale: WorldText sizes
	// the bubble by scaling it, and the Label3D over the card keeps that
	// scale too (without it, far text outgrew its card).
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
	ALPHA = color.a * fade * (1.0 - smoothstep(-edge, edge, d));
}
