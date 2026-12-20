// Neon animation (0.4.0 M20-A), shared by neon.gdshader and holo.gdshader.
// A material holds up to 15 rows (WS_material "anims"); each vertex names
// one in TEXCOORD_1.y (0 is still). A row is (kind, speed in Hz, phase):
// kind 1 blink, 2 pulse, 3 scroll, 4 flicker. Global ws_motion is 0 when
// the person turned on Reduce motion: every sign then holds steady.

global uniform float ws_motion;

uniform vec4 anims[16];

float neon_hash(float n) {
	return fract(sin(n * 12.9898) * 43758.5453);
}

// How lit a sign is now, 0 to 1. p: the point in the world (scroll runs
// along the ground's diagonal, so it works on signs facing any way).
float neon_level(float slot, vec3 p, float time) {
	int i = int(slot + 0.5);
	if (i <= 0 || i > 15 || ws_motion < 0.5) {
		return 1.0;
	}
	vec4 a = anims[i];
	float t = time * a.y + a.z;
	int kind = int(a.x + 0.5);
	if (kind == 1) {
		return mix(0.08, 1.0, step(0.5, fract(t)));
	}
	if (kind == 2) {
		return 0.55 + 0.45 * sin(6.2831853 * t);
	}
	if (kind == 3) {
		float band = fract(t - (p.x + p.z) * 0.25);
		return 0.3 + 0.7 * smoothstep(0.6, 1.0, band);
	}
	if (kind == 4) {
		return neon_hash(floor(t * 4.0) + floor(p.y)) > 0.85 ? 0.15 : 1.0;
	}
	return 1.0;
}
