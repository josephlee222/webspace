// sky() for the webspace_sky variants (included after webspace_sky.gdshaderinc).
void sky() {
	vec3 dir = EYEDIR;
#if defined(CLOUDS_HALF)
	if (AT_HALF_RES_PASS) {
		vec4 c = clouds(dir);
		COLOR = c.rgb;
		ALPHA = c.a;
	} else {
		vec3 col = sky_colour(dir, AT_CUBEMAP_PASS);
		if (!AT_CUBEMAP_PASS) {
			col = mix(col, HALF_RES_COLOR.rgb, HALF_RES_COLOR.a);
		}
		COLOR = light_out(silhouette(dir, col, AT_CUBEMAP_PASS));
	}
#elif defined(CLOUDS_QUARTER)
	if (AT_QUARTER_RES_PASS) {
		vec4 c = clouds(dir);
		COLOR = c.rgb;
		ALPHA = c.a;
	} else {
		vec3 col = sky_colour(dir, AT_CUBEMAP_PASS);
		if (!AT_CUBEMAP_PASS) {
			col = mix(col, QUARTER_RES_COLOR.rgb, QUARTER_RES_COLOR.a);
		}
		COLOR = light_out(silhouette(dir, col, AT_CUBEMAP_PASS));
	}
#else
	vec3 col = sky_colour(dir, AT_CUBEMAP_PASS);
	if (!AT_CUBEMAP_PASS) {
		vec4 c = clouds(dir);
		col = mix(col, c.rgb, c.a);
	}
	COLOR = light_out(silhouette(dir, col, AT_CUBEMAP_PASS));
#endif
}
