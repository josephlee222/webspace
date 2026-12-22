// Traffic: one MultiMesh per lane model; every car is the same mesh, moved
// along the lane's path here on the GPU, so a lane of a hundred cars costs one
// draw and no per-car work on the CPU. TrafficLane sets `phase` (where the
// first car is along the lane, 0 to 1) each frame from the shared clock;
// INSTANCE_CUSTOM.x is each car's place behind it. The model's point (0, 0, 0)
// rides the path, its front (-Z) facing the way it goes. The look is the voxel
// kit's: vertex colour times the grain, with neon parts (TEXCOORD_1 strength
// and animation row) glowing.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

#include "res://runtime/looks/light_space.gdshaderinc"
#include "res://runtime/neon/neon_anim.gdshaderinc"

const int MAX_POINTS = 65;

uniform sampler2D grain : source_color, filter_nearest_mipmap, repeat_enable, hint_default_white;
uniform vec4 base_color : source_color = vec4(1.0);
uniform vec2 uv_scale = vec2(1.0);
uniform vec2 uv_offset = vec2(0.0);
uniform float roughness = 0.92;
uniform float metallic = 0.0;
// The mesh colours are stored sRGB (VertexColours) instead of linear.
uniform bool srgb_colors = false;
// A plain glow material's emission (linear), if any.
uniform vec3 emission = vec3(0.0);
// Neon parts: emission from the colour at TEXCOORD_1.x strength.
uniform bool neon = false;
uniform float glow = 1.0;

// The path: xyz, and w the distance from its start in metres. A looping
// lane repeats its first point at the end.
uniform vec4 points[MAX_POINTS];
uniform int point_count = 2;
// The path's length, and how far a car goes before it is back where it
// started: the length when looping, twice it when going back and forth.
uniform float path_length = 1.0;
uniform float travel = 1.0;
uniform float phase = 0.0;

global uniform float ws_wet;

varying float v_strength;
varying flat float v_slot;
varying vec3 v_world;
varying float v_up;

void vertex() {
	float d = fract(phase + INSTANCE_CUSTOM.x) * travel;
	float dir = 1.0;
	if (d > path_length) {  // back and forth: on the way back
		d = travel - d;
		dir = -1.0;
	}
	int i = 0;
	for (int k = 1; k < point_count - 1; k++) {
		if (points[k].w <= d) {
			i = k;
		}
	}
	vec4 a = points[i];
	vec4 b = points[i + 1];
	vec3 pos = mix(a.xyz, b.xyz, clamp((d - a.w) / max(b.w - a.w, 1e-4), 0.0, 1.0));
	vec3 fwd = normalize(b.xyz - a.xyz) * dir;
	vec3 side = cross(fwd, vec3(0.0, 1.0, 0.0));
	side = dot(side, side) < 1e-6 ? vec3(1.0, 0.0, 0.0) : normalize(side);
	vec3 up = cross(side, fwd);
	mat3 turn = mat3(side, up, -fwd);  // the model's -Z goes forward
	VERTEX = turn * VERTEX + pos;
	NORMAL = turn * NORMAL;
	v_strength = UV2.x;
	v_slot = UV2.y;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_up = (MODEL_MATRIX * vec4(NORMAL, 0.0)).y;
}

void fragment() {
	vec3 c = (srgb_colors ? srgb_to_light(COLOR.rgb) : COLOR.rgb) * light_in(base_color.rgb);
	ALBEDO = light_out(c * light_in(texture(grain, UV * uv_scale + uv_offset).rgb));
	float wet = ws_wet * smoothstep(0.3, 0.9, v_up);  // wet roofs shine
	ROUGHNESS = mix(roughness, roughness * 0.35, wet);
	METALLIC = metallic;
	vec3 shine = emission;
	if (neon) {
		shine += c * v_strength * glow * neon_level(v_slot, v_world, TIME);
	}
	EMISSION = light_out(shine);
}
