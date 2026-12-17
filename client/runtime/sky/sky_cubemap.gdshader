// A space's cubemap sky (environment.skybox.cubemap): six faces, +X -X +Y
// -Y +Z -Z, drawn as they are.
shader_type sky;

uniform samplerCube faces : source_color, filter_linear_mipmap;

void sky() {
	COLOR = texture(faces, EYEDIR).rgb;
}
