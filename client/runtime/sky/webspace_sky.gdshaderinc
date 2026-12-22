// The app's sky: a colour gradient with a horizon glow, sun and moon discs,
// stars, stylised clouds and a far horizon silhouette. Every look comes from
// uniforms that SpaceEnvironment sets from SkyPresets and the manifest's
// environment.skybox; nothing here reads TIME. The megacity skyline's windows
// twinkle through the global uniform ws_twinkle, stepped a few times a second,
// which like ws_cloud_offset never re-lights.
//
// Cost on phones: Godot re-renders the sky's lighting cubemap whenever a
// uniform changes, so the cubemap pass (AT_CUBEMAP_PASS) sees only the
// gradient, glow and silhouette. Clouds drift through the global uniform
// ws_cloud_offset, which does not touch the material, so drifting clouds
// never re-light the scene. The variants pick where the clouds are drawn:
// CLOUDS_HALF / CLOUDS_QUARTER in a low-resolution pass (Forward+, Mobile),
// or inline (Compatibility, which has no such passes).
//
// Compatibility gives `source_color` uniforms as they are set, so SpaceSky sets
// them linear there (cheaper than light_in() for every pixel).

#include "res://runtime/looks/light_space.gdshaderinc"

uniform vec3 sky_top : source_color = vec3(0.38, 0.6, 0.9);
uniform vec3 sky_horizon : source_color = vec3(0.86, 0.92, 0.97);
uniform vec3 ground_color : source_color = vec3(0.45, 0.5, 0.42);
// Bends the gradient: below 1 the horizon colour climbs higher.
uniform float gradient_curve = 0.6;

// Direction towards the sun and the moon (unit vectors).
uniform vec3 sun_direction = vec3(0.0, 0.7, -0.7);
uniform vec3 sun_color : source_color = vec3(1.0, 0.95, 0.85);
// 0 hides the disc (night, below the horizon).
uniform float sun_amount = 1.0;
// cos of the disc's angular radius.
uniform float sun_disc = 0.9995;
// Warm haze around the sun and along the horizon under it.
uniform vec3 glow_color : source_color = vec3(1.0, 0.85, 0.6);
uniform float glow_amount = 0.35;

uniform vec3 moon_direction = vec3(0.0, -0.7, 0.7);
uniform vec3 moon_color : source_color = vec3(0.9, 0.93, 1.0);
uniform float moon_amount = 0.0;
uniform float star_amount = 0.0;

uniform float cloud_cover = 0.35;
uniform vec3 cloud_color : source_color = vec3(1.0);
uniform vec3 cloud_shade : source_color = vec3(0.78, 0.82, 0.9);
// Larger is smaller clouds.
uniform float cloud_scale = 1.6;
global uniform vec2 ws_cloud_offset;

// 0 none, 1 hills, 2 city, 3 trees, 4 megacity (skyline "megacity", 0.4.0).
uniform int horizon_kind = 0;
uniform vec3 horizon_color : source_color = vec3(0.55, 0.66, 0.6);
// Megacity: the glow the city throws on the haze, and its lit windows.
uniform vec3 city_glow : source_color = vec3(0.42, 0.16, 0.5);
uniform float window_amount = 1.0;
global uniform float ws_twinkle;


float hash12(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash12(i);
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * value_noise(p);
		p = p * 2.03 + vec2(17.1, 9.2);
		a *= 0.5;
	}
	return v;
}

// Clouds on a flat layer overhead: rgb and coverage.
vec4 clouds(vec3 dir) {
	if (cloud_cover <= 0.0 || dir.y <= 0.0) {
		return vec4(0.0);
	}
	vec2 p = dir.xz / (dir.y + 0.12) * cloud_scale + ws_cloud_offset;
	float n = fbm(p);
	float edge = 1.0 - cloud_cover;
	float a = smoothstep(edge - 0.06, edge + 0.12, n) * smoothstep(0.0, 0.18, dir.y);
	float lit = smoothstep(edge, edge + 0.45, n);
	vec3 c = mix(cloud_color, cloud_shade, lit * 0.8);
	float toward_sun = max(dot(dir, sun_direction), 0.0);
	c += glow_color * pow(toward_sun, 6.0) * 0.35 * sun_amount;
	return vec4(c, a);
}

// The silhouette's height above the horizon (radians) at an azimuth.
float horizon_height(float az, int kind, float layer) {
	if (kind == 1) {
		float s = layer * 2.7;
		return 0.03 + 0.022 * sin(az * 3.0 + 1.3 + s) + 0.013 * sin(az * 7.0 + 0.4 + s)
				+ 0.006 * sin(az * 17.0 + 2.1 + s) - layer * 0.012;
	}
	if (kind == 2) {
		float cells = 90.0 + layer * 40.0;
		float cell = floor((az + PI) / (2.0 * PI) * cells);
		float h = hash12(vec2(cell, layer * 7.0));
		float tall = step(0.82, hash12(vec2(cell, 3.0 + layer)));
		return 0.012 + h * 0.03 + tall * 0.035 - layer * 0.008;
	}
	if (kind == 4) {
		// Dense towers in two bands, a few far taller, and one spire.
		float cells = 140.0 + layer * 60.0;
		float cell = floor((az + PI) / (2.0 * PI) * cells);
		float h = hash12(vec2(cell, 11.0 + layer * 7.0));
		float tall = step(0.88, hash12(vec2(cell, 13.0 + layer)));
		float spire = layer < 0.5 ? 0.0 : (1.0 - smoothstep(0.0, 0.006, abs(az - 0.9))) * 0.22;
		return 0.02 + h * 0.045 + tall * 0.06 - layer * 0.006 + spire;
	}
	if (kind == 3) {
		float rows = 0.024 + 0.008 * sin(az * 5.0 + layer * 3.0);
		float crowns = 0.011 * abs(sin(az * (55.0 + layer * 20.0))) + 0.006 * abs(sin(az * 131.0));
		return rows + crowns - layer * 0.01;
	}
	return -1.0;
}

// The megacity skyline: haze lit from below by the city, two bands of
// towers, lit windows on the near band (twinkling, not in the lighting
// cubemap) and a glowing spire tip.
vec3 megacity(vec3 dir, vec3 col, bool cubemap) {
	float el = asin(clamp(dir.y, -1.0, 1.0));
	// The city's glow on the haze: strongest at the horizon, fading up the
	// sky and quickly below it (the lower half lights the space's floor
	// through the sky's ambient light). The light probe (the cubemap pass)
	// takes a softer glow, so the space is tinted, not flooded.
	float haze = el > 0.0 ? exp(-el * 9.0) : exp(el * 40.0);
	col += city_glow * haze * (cubemap ? 0.3 : 0.6);
	if (el > 0.4) {
		return col;
	}
	float az = atan(dir.x, dir.z);
	float far_h = horizon_height(az, 4, 0.0);
	float near_h = horizon_height(az, 4, 1.0);
	vec3 far_c = mix(horizon_color, city_glow, 0.35);
	if (el < far_h && el > -0.02) {
		col = far_c;
	}
	if (el < near_h && el > -0.02) {
		col = horizon_color * 0.8;
		if (!cubemap && window_amount > 0.0) {
			vec2 w = vec2((az + PI) * 900.0, el * 520.0);
			vec2 cell = floor(w);
			vec2 f = fract(w);
			float lit = step(0.62, hash12(cell + floor(ws_twinkle * 0.05 + hash12(cell.yx) * 20.0) * 0.37));
			float pane = step(0.25, f.x) * step(f.x, 0.75) * step(0.3, f.y) * step(f.y, 0.8);
			float pick = hash12(cell * 1.7);
			vec3 tint = pick < 0.6 ? vec3(1.0, 0.78, 0.45) : (pick < 0.8 ? vec3(0.3, 0.95, 1.0) : vec3(1.0, 0.3, 0.85));
			col += tint * lit * pane * window_amount * 0.9 * smoothstep(-0.02, 0.0, el);
		}
	}
	float tip = 1.0 - smoothstep(0.0, 0.01, length(vec2(az - 0.9, (el - near_h) * 1.6)));
	col += city_glow * 3.0 * tip * step(0.2, near_h);
	return col;
}

vec3 silhouette(vec3 dir, vec3 col, bool cubemap) {
	if (horizon_kind == 4) {
		return megacity(dir, col, cubemap);
	}
	if (horizon_kind == 0 || dir.y > 0.12) {
		return col;
	}
	float el = asin(clamp(dir.y, -1.0, 1.0));
	float az = atan(dir.x, dir.z);
	// A far layer, hazy, then a near one.
	float far_h = horizon_height(az, horizon_kind, 0.0);
	float near_h = horizon_height(az, horizon_kind, 1.0);
	vec3 far_c = mix(horizon_color, sky_horizon, 0.55);
	if (el < far_h && el > -0.02) {
		col = far_c;
	}
	if (el < near_h && el > -0.02) {
		col = mix(horizon_color, sky_horizon, 0.25);
	}
	return col;
}

vec3 gradient(vec3 dir) {
	vec3 col;
	if (dir.y >= 0.0) {
		col = mix(sky_horizon, sky_top, pow(clamp(dir.y, 0.0, 1.0), gradient_curve));
	} else {
		// Below the horizon: far land (the silhouette's hazy colour, when
		// there is one) fading into the ground under the space.
		vec3 far_land = horizon_kind == 0 ? sky_horizon : mix(horizon_color, sky_horizon, 0.55);
		col = mix(far_land, ground_color, smoothstep(0.0, 0.25, -dir.y));
	}
	// Glow: around the sun, and along the horizon beneath it.
	float toward = max(dot(dir, sun_direction), 0.0);
	float flat_toward = max(dot(normalize(vec3(dir.x, 0.0, dir.z) + 1e-5), normalize(vec3(sun_direction.x, 0.0, sun_direction.z) + 1e-5)), 0.0);
	float near_horizon = 1.0 - smoothstep(0.0, 0.35, abs(dir.y));
	float g = pow(toward, 12.0) * 0.6 + pow(flat_toward, 3.0) * near_horizon * 0.5;
	return col + glow_color * g * glow_amount;
}

vec3 stars(vec3 dir) {
	if (star_amount <= 0.0 || dir.y < -0.05) {
		return vec3(0.0);
	}
	vec3 p = dir * 160.0;
	vec3 cell = floor(p);
	float h = hash13(cell);
	if (h < 0.965) {
		return vec3(0.0);
	}
	vec3 at = vec3(hash13(cell + 1.7), hash13(cell + 5.3), hash13(cell + 9.1));
	float d = length(fract(p) - at);
	float b = smoothstep(0.22, 0.0, d) * (h - 0.965) / 0.035;
	return vec3(b) * star_amount * smoothstep(-0.05, 0.15, dir.y);
}

vec3 discs(vec3 dir, vec3 col) {
	float s = dot(dir, sun_direction);
	if (sun_amount > 0.0 && s > sun_disc - 0.0004) {
		float edge = smoothstep(sun_disc - 0.0004, sun_disc, s);
		col = mix(col, sun_color * 4.0, edge * sun_amount);
	}
	float m = dot(dir, moon_direction);
	float moon_disc = sun_disc - 0.0001;
	if (moon_amount > 0.0 && m > moon_disc - 0.0003) {
		float edge = smoothstep(moon_disc - 0.0003, moon_disc, m);
		// A soft crescent: the disc's lit side faces where the sun is.
		vec3 lit_side = normalize(sun_direction - moon_direction * dot(sun_direction, moon_direction) + vec3(0.0, 1e-4, 0.0));
		float phase = 0.55 + 0.45 * clamp(dot(normalize(dir - moon_direction + vec3(1e-5)), lit_side), -1.0, 1.0);
		col = mix(col, moon_color * 1.6 * phase, edge * moon_amount);
	}
	return col;
}

// Everything but the clouds and the silhouette, which go on top.
vec3 sky_colour(vec3 dir, bool cubemap) {
	vec3 col = gradient(dir);
	if (!cubemap) {
		col += stars(dir);
		col = discs(dir, col);
	}
	return col;
}
