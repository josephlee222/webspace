// Colour maths that comes out the same on every renderer.
//
// Forward+ and Mobile hand a shader linear light: `source_color` uniforms and
// textures arrive linear, and ALBEDO and EMISSION are read as linear. The
// Compatibility renderer (browsers) hands them over as stored, sRGB, and turns
// ALBEDO and EMISSION linear itself. A shader that multiplies a colour by a
// strength, or by a mesh colour (linear in glTF files), then comes out
// far too dark there: a neon city went nearly black.
//
// See-through things differ too: it blends them on the screen, the others in
// light, where a dark card over a bright wall covers far less.
//
// So: light_in() around every `source_color` value, do the maths in linear
// light, light_out() around what goes to ALBEDO or EMISSION. Both do nothing on
// the other renderers. dark_cover() around the ALPHA of a dark card.

vec3 srgb_to_light(vec3 stored) {
	return mix(pow((stored + 0.055) / 1.055, vec3(2.4)), stored / 12.92, lessThan(stored, vec3(0.04045)));
}

#if CURRENT_RENDERER == RENDERER_COMPATIBILITY

vec3 light_in(vec3 stored) {
	return srgb_to_light(stored);
}

float dark_cover(float share) {
	return share;
}

vec3 light_out(vec3 light) {
	light = max(light, vec3(0.0));
	return mix(1.055 * pow(light, vec3(1.0 / 2.4)) - 0.055, light * 12.92, lessThan(light, vec3(0.0031308)));
}

#else

vec3 light_in(vec3 stored) {
	return stored;
}

vec3 light_out(vec3 light) {
	return light;
}

// The ALPHA with which something dark hides `share` of what is behind it, as
// seen on the screen.
float dark_cover(float share) {
	return 1.0 - pow(1.0 - share, 2.2);
}

#endif
