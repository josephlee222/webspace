// Voxels lit by baked neon spill: WS_material kind "voxel" with "light":
// "TEXCOORD_1". The voxel kit bakes the light that neon throws on nearby cubes
// into each corner (neon.pack_light: levels 0 to 63 in steps of 1/16, as (r +
// 64 g, b), whole numbers small enough to come through Godot's attribute
// compression); it is unpacked per vertex, blended across the face and added
// as emission, so a neon street lights its walls and wet ground with no lights
// at run time. Otherwise the look of the glTF voxel material: vertex colour
// times the grain texture.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

#include "res://runtime/looks/light_space.gdshaderinc"

uniform sampler2D grain : source_color, filter_nearest_mipmap, repeat_enable, hint_default_white;
uniform vec4 base_color : source_color = vec4(1.0);
// The glTF texture transform (KHR_texture_transform), if any.
uniform vec2 uv_scale = vec2(1.0);
uniform vec2 uv_offset = vec2(0.0);
uniform float roughness = 0.92;
uniform float metallic = 0.0;
// How strongly baked light shows (1 = as baked).
uniform float spill = 1.0;
// Night walls are dark (a few percent of light comes back), so spill on
// them alone would be lost; every lit face reflects at least this much of
// the light's own colour, as wet and glossy city surfaces do. Without it
// only bloom (not on Low or the Compatibility renderer) hinted at spill.
uniform float spill_floor = 0.12;

const float STEP = 1.0 / 16.0;

// Wet ground (environment.weather.wet, SpaceWeather): 0 dry, 1 soaked.
global uniform float ws_wet;

varying vec3 v_light;
varying float v_up;

void vertex() {
	float rg = floor(UV2.x + 0.5);
	float g = floor(rg / 64.0);
	v_light = vec3(rg - g * 64.0, g, floor(UV2.y + 0.5)) * STEP;
	v_up = (MODEL_MATRIX * vec4(NORMAL, 0.0)).y;
}

void fragment() {
	vec3 albedo = COLOR.rgb * light_in(base_color.rgb) * light_in(texture(grain, UV * uv_scale + uv_offset).rgb);
	ALBEDO = light_out(albedo);
	// Wet: floors and roofs shine the most, walls a little.
	float wet = ws_wet * mix(0.35, 1.0, smoothstep(0.3, 0.9, v_up));
	ROUGHNESS = mix(roughness, roughness * 0.25, wet);
	SPECULAR = mix(0.5, 0.7, wet);
	METALLIC = metallic;
	EMISSION = light_out((albedo + vec3(spill_floor)) * v_light * spill);
}
