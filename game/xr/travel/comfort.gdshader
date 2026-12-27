shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled, depth_test_disabled, depth_draw_never;

uniform float cover : hint_range(0.0, 1.0) = 0.0;
uniform float vignette : hint_range(0.0, 1.0) = 0.0;

void vertex() {
	// This quad fills each eye's render target independently, with no parallax.
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	float edge = smoothstep(0.38, 0.97, length(UV * 2.0 - 1.0));
	ALBEDO = vec3(0.0);
	ALPHA = mix(edge * vignette, 1.0, cover);
}
