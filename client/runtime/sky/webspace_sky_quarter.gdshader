// Low and Medium tiers: clouds drawn at quarter resolution. See
// webspace_sky.gdshaderinc.
shader_type sky;
render_mode use_quarter_res_pass;

#define CLOUDS_QUARTER
#include "res://runtime/sky/webspace_sky.gdshaderinc"
#include "res://runtime/sky/webspace_sky_main.gdshaderinc"
