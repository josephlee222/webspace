// Compatibility renderer (no low-resolution sky passes): clouds drawn in
// the full pass. See webspace_sky.gdshaderinc.
shader_type sky;

#include "res://runtime/sky/webspace_sky.gdshaderinc"
#include "res://runtime/sky/webspace_sky_main.gdshaderinc"
