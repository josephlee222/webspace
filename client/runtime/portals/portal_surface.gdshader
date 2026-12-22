// What fills a styled portal's opening (PortalLook). One shader for every
// preset so each portal is a single draw. Works on the Compatibility renderer:
// no screen or depth reads.
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_never;

#include "res://runtime/looks/light_space.gdshaderinc"

// 0 clear, 1 swirl, 2 shimmer, 3 stars, 4 fire, 5 picture (texture or preview)
uniform int preset = 0;
uniform vec3 tint : source_color = vec3(0.35, 0.7, 1.0);
uniform sampler2D picture : source_color, filter_linear_mipmap, repeat_enable;
uniform bool has_picture = false;
uniform vec2 scroll = vec2(0.0);
// 0 rectangle, 1 arch (rounded top of height arch_ry), 2 ellipse
uniform int shape = 0;
uniform vec2 size = vec2(1.6, 2.4);
uniform float arch_ry = 0.8;
// 1 = moving, 0 = still (Reduce motion)
uniform float speed = 1.0;
// 1 = open, lower dims it (closed portals)
uniform float strength = 1.0;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0)), u.x), u.y);
}

float fbm(vec2 p) {
	return noise(p) * 0.55 + noise(p * 2.1) * 0.3 + noise(p * 4.3) * 0.15;
}

// 0 outside the opening, 1 inside, soft over the last few centimetres.
float mask(vec2 p) {
	float half_w = size.x * 0.5;
	float edge = 0.03;
	if (shape == 2) {
		vec2 q = (p - vec2(0.0, size.y * 0.5)) / vec2(half_w, size.y * 0.5);
		return 1.0 - smoothstep(1.0 - edge * 2.0, 1.0, length(q));
	}
	float side = 1.0 - smoothstep(half_w - edge, half_w, abs(p.x));
	if (shape == 1 && p.y > size.y - arch_ry) {
		vec2 q = vec2(p.x / half_w, (p.y - (size.y - arch_ry)) / arch_ry);
		return 1.0 - smoothstep(1.0 - edge * 2.0, 1.0, length(q));
	}
	return side * (1.0 - smoothstep(size.y - edge, size.y, p.y));
}

void fragment() {
	vec3 light = light_in(tint);
	// metres across the opening: x from the middle, y up from the floor
	vec2 p = vec2((UV.x - 0.5) * size.x, (1.0 - UV.y) * size.y);
	float t = TIME * speed;
	vec3 col = light;
	float a = 0.35;
	if (preset == 1) {
		vec2 d = p - vec2(0.0, size.y * 0.5);
		float r = length(d / size.yy);
		float ang = atan(d.y, d.x);
		float v = sin(ang * 3.0 + r * 18.0 - t * 2.5) * 0.5 + 0.5;
		col = mix(light * 0.45, light * 1.3 + 0.25, v * (1.0 - r));
		a = 0.8;
	} else if (preset == 2) {
		float v = sin(p.y * 9.0 + t * 3.0 + sin(p.x * 6.0 + t * 1.3) * 1.5) * 0.5 + 0.5;
		col = mix(light * 0.8, vec3(1.0), v * 0.35);
		a = 0.45 + v * 0.25;
	} else if (preset == 3) {
		vec2 cell = floor(p * 14.0);
		float h = hash(cell);
		vec2 in_cell = fract(p * 14.0) - 0.5;
		float star = step(0.9, h) * (1.0 - smoothstep(0.08, 0.2, length(in_cell)));
		float twinkle = 0.55 + 0.45 * sin(t * 3.0 + h * 40.0);
		col = mix(light * 0.12, vec3(1.0), star * twinkle) + light * 0.2 * fbm(p * 2.0 + t * 0.1);
		a = 0.92;
	} else if (preset == 4) {
		float n = fbm(p * vec2(3.0, 2.2) - vec2(0.0, t * 1.6));
		float heat = clamp(n * 1.7 - p.y / size.y * 0.9, 0.0, 1.0);
		col = mix(light * 0.5, vec3(1.0, 0.92, 0.6), heat * heat);
		a = smoothstep(0.1, 0.5, heat) * 0.85 + 0.1;
	} else if (preset == 5 && has_picture) {
		col = light_in(texture(picture, UV + scroll * t).rgb);
		a = 0.95;
	} else {
		float glow = smoothstep(0.0, 0.6, abs(UV.x - 0.5) * 2.0);
		col = light + glow * 0.15;
		a = 0.3 + glow * 0.15;
	}
	ALBEDO = light_out(col * mix(0.35, 1.0, strength));
	ALPHA = a * mask(p) * mix(0.5, 1.0, strength);
}
