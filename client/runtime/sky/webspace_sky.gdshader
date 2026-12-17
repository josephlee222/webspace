// High tier: clouds drawn at half resolution. See webspace_sky.gdshaderinc.
shader_type sky;
render_mode use_half_res_pass;

#define CLOUDS_HALF
#include "res://runtime/sky/webspace_sky.gdshaderinc"
#include "res://runtime/sky/webspace_sky_main.gdshaderinc"
