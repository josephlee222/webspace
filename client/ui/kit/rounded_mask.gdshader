// Rounds the corners of whatever a CanvasItem draws (U1 Thumbnail): one
// pass, no clip buffer, so a grid of thumbnails stays cheap on phones.
shader_type canvas_item;

// Corner radii in local pixels: top-left, top-right, bottom-right, bottom-left.
uniform vec4 radii = vec4(0.0);
// The item's size in local pixels.
uniform vec2 box_size = vec2(1.0);

varying vec2 local_pos;

void vertex() {
	local_pos = VERTEX;
}

void fragment() {
	vec2 half_size = box_size * 0.5;
	vec2 p = local_pos - half_size;
	float r = p.x < 0.0 ? (p.y < 0.0 ? radii.x : radii.w) : (p.y < 0.0 ? radii.y : radii.z);
	vec2 q = abs(p) - half_size + vec2(r);
	float d = min(max(q.x, q.y), 0.0) + length(max(q, vec2(0.0))) - r;
	COLOR.a *= clamp(0.5 - d, 0.0, 1.0);
}
