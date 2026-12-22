// The water of every space: WsWater makes one material per glTF water material
// (WS_material kind "water", or Blender extras "ws:kind": "water").
//
// Two 64 px scrolling normal maps ripple the surface; top faces move with
// the water's flow, side faces scroll down (falling water). Grazing views
// shine with the sky's colour (global ws_water_sky; its alpha is 0 on Low
// quality), and voxel water foams at the shore (TEXCOORD_1.x from the
// voxel mesher; no depth texture, so it works on every renderer).
// With crisp edges (global ws_crisp) the ripples step by whole texels,
// like the voxels around them. While it rains (global ws_rain, 0.4.0)
// drops ring the top faces.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

#include "res://runtime/looks/light_space.gdshaderinc"

global uniform vec4 ws_water_sky;
global uniform float ws_crisp;
global uniform float ws_rain;

uniform sampler2D normal_a : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_b : hint_normal, filter_linear_mipmap, repeat_enable;
uniform vec4 base_color : source_color = vec4(1.0);
// Mesh colours (voxel water) multiply base_color; off for meshes without.
uniform bool use_vertex_color = true;
// TEXCOORD_0 is the flow in metres a second and TEXCOORD_1.x the shore
// (voxel water); off: `flow` for the whole material and no foam.
uniform bool vertex_flow = false;
uniform bool vertex_shore = false;
uniform vec2 flow = vec2(0.0);
uniform vec3 foam_color : source_color = vec3(0.93, 0.97, 1.0);
// Normal-map tiles per metre, and how far the ripples tilt the surface.
uniform float tiles_per_metre = 0.35;
uniform float ripple = 0.35;
uniform float fall_speed = 1.6;

const float TEXELS = 64.0;

varying vec3 world_pos;
varying vec3 world_nrm;
varying vec2 v_flow;
varying float v_shore;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_flow = vertex_flow ? UV : flow;
	v_shore = vertex_shore ? UV2.x : 0.0;
}

// Crisp edges: snap to whole texels of the mip level the GPU would pick, so
// the ripples look like voxel art near and far without shimmering.
vec2 snap(vec2 uv) {
	if (ws_crisp < 0.5) {
		return uv;
	}
	vec2 t = uv * TEXELS;
	float lod = max(0.0, floor(log2(max(length(dFdx(t)), length(dFdy(t))))));
	float res = TEXELS / exp2(lod);
	return (floor(uv * res) + 0.5) / res;
}

float rain_hash(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

// Rain rings: one drop per 0.7 m cell at a time of its own, its ring
// growing and fading over a second; the slope tilts the surface.
vec2 rain_rings(vec2 p, float t) {
	vec2 cell = floor(p / 0.7);
	vec2 sum = vec2(0.0);
	for (int i = 0; i < 9; i++) {
		vec2 c0 = cell + vec2(float(i % 3) - 1.0, float(i / 3) - 1.0);
		float phase = rain_hash(c0);
		if (phase > ws_rain + 0.15) {
			continue;  // light rain: fewer cells have drops
		}
		float age = fract(t * 0.9 + phase * 7.0);
		vec2 centre = (c0 + vec2(rain_hash(c0 + 3.1), rain_hash(c0 + 7.7))) * 0.7;
		vec2 d = p - centre;
		float r = length(d);
		float front = r - age * 0.45;
		float ring = sin(front * 40.0) * exp(-abs(front) * 30.0) * (1.0 - age);
		sum += (r > 1e-4 ? d / r : vec2(0.0)) * ring;
	}
	return sum;
}

vec2 ripples(vec2 uv_a, vec2 uv_b) {
	vec2 a = texture(normal_a, snap(uv_a)).xy * 2.0 - 1.0;
	vec2 b = texture(normal_b, snap(uv_b)).xy * 2.0 - 1.0;
	return (a + b) * 0.5;
}

void fragment() {
	float s = tiles_per_metre;
	float t = TIME;
	vec3 n;
	float foam = 0.0;
	if (world_nrm.y > 0.5) {
		vec2 p = world_pos.xz * s;
		vec2 drift = v_flow * s * t;
		vec2 r = ripples(p + drift + vec2(0.021, 0.013) * t, p * 1.7 + drift * 1.3 - vec2(0.017, 0.026) * t);
		if (ws_rain > 0.0) {
			r += rain_rings(world_pos.xz, t) * 0.6;
		}
		n = normalize(vec3(r.x * ripple, 1.0, r.y * ripple));
		float edge = v_shore + (r.x - r.y) * 0.25;
		foam = smoothstep(0.55, 0.8, edge);
	} else {
		// Falling water: along the face and down.
		vec3 across = normalize(cross(vec3(0.0, 1.0, 0.0), world_nrm) + vec3(1e-4, 0.0, 0.0));
		vec2 p = vec2(dot(world_pos, across), world_pos.y) * s;
		vec2 r = ripples(p + vec2(0.0, fall_speed * s * t), p * 1.6 + vec2(0.0, fall_speed * 1.4 * s * t));
		n = normalize(world_nrm + across * r.x * ripple * 1.5 + vec3(0.0, r.y * ripple * 1.5, 0.0));
		foam = smoothstep(0.35, 0.9, r.y * 0.5 + 0.5) * 0.35;
	}
	vec3 albedo = light_in(base_color.rgb) * (use_vertex_color ? COLOR.rgb : vec3(1.0));
	vec3 view_dir = normalize(CAMERA_POSITION_WORLD - world_pos);
	float fresnel = pow(1.0 - clamp(dot(n, view_dir), 0.0, 1.0), 4.0);
	albedo = mix(albedo, ws_water_sky.rgb, fresnel * ws_water_sky.a);
	ALBEDO = light_out(mix(albedo, light_in(foam_color), foam));
	ALPHA = mix(base_color.a, 1.0, max(foam, fresnel * ws_water_sky.a * 0.6));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	ROUGHNESS = mix(0.08, 0.7, foam);
	SPECULAR = 0.5;
	METALLIC = 0.0;
}
