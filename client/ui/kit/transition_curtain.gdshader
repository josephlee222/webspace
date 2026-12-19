// The curtain between spaces (v0.3 M16.8, TransitionCurtain): `cover` runs
// 0 (the world shows) to 1 (only the background colour), the same way in
// and back out. Kinds match PortalStyle.TRANSITIONS: 0 fade, 1 iris,
// 2 warp, 3 white, 4 ink. One full-screen pass; only warp reads the screen.
shader_type canvas_item;
render_mode unshaded;

uniform sampler2D screen : hint_screen_texture, filter_linear_mipmap;
uniform float cover : hint_range(0.0, 1.0) = 0.0;
uniform int kind = 0;
uniform vec4 accent : source_color = vec4(0.35, 0.7, 1.0, 1.0);
// Width / height of the screen, so circles stay round.
uniform float aspect = 1.0;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0)), u.x), u.y);
}

void fragment() {
	// The ColorRect's colour: what the curtain closes to.
	vec4 bg = COLOR;
	vec2 p = (UV - 0.5) * vec2(aspect, 1.0);
	float r = length(p);
	float r_max = length(vec2(aspect, 1.0) * 0.5);
	vec3 c = bg.rgb;
	float a = cover;
	if (kind == 1) {
		// Iris: a circle closes on the middle of the screen, with a rim in
		// the portal's colour.
		float edge = (1.0 - cover) * r_max * 1.04;
		float w = 0.006;
		a = smoothstep(edge - w, edge + w, r);
		float rim = (1.0 - smoothstep(0.004, 0.018, abs(r - edge))) * step(0.002, cover) * step(cover, 0.998);
		c = mix(c, accent.rgb, rim);
		a = max(a, rim);
	} else if (kind == 2) {
		// Warp: the world twists and pulls into the middle, takes on the
		// portal's colour, then the background closes over it.
		float k = cover * cover;
		vec2 d = UV - 0.5;
		float turn = k * 5.0 * (1.0 - clamp(r / r_max, 0.0, 1.0));
		vec2 w = mat2(vec2(cos(turn), sin(turn)), vec2(-sin(turn), cos(turn))) * d * (1.0 - 0.55 * k);
		vec3 world = textureLod(screen, SCREEN_UV + (w - d), k * 3.0).rgb;
		world = mix(world, accent.rgb, k * 0.45);
		c = mix(world, bg.rgb, smoothstep(0.55, 1.0, cover));
		a = step(0.001, cover);
	} else if (kind == 3) {
		// White: a flash to white at the middle of the way, then the
		// background.
		float t = cover * 2.0;
		c = mix(vec3(1.0), bg.rgb, clamp(t - 1.0, 0.0, 1.0));
		a = clamp(t, 0.0, 1.0);
	} else if (kind == 4) {
		// Ink: a blot spreads out from the middle with a ragged, coloured
		// edge.
		float n = noise(p * 5.0) * 0.6 + noise(p * 13.0) * 0.4;
		float field = r / r_max + (n - 0.5) * 0.45;
		float reach = cover * 1.35 - 0.1;
		a = 1.0 - smoothstep(reach - 0.015, reach + 0.015, field);
		float rim = (1.0 - smoothstep(0.0, 0.05, abs(field - reach - 0.03))) * step(0.002, cover) * step(cover, 0.998);
		c = mix(c, accent.rgb * 0.8, rim * (1.0 - a));
		a = max(a, rim * 0.85);
	}
	COLOR = vec4(c, a * bg.a);
}
