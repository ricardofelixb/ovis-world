shader_type spatial;

uniform sampler2D grain : hint_normal, filter_linear_mipmap_anisotropic;

void fragment() {
	// The bright coral enamel and brass pin share a surface with the felt.
	float glaze = smoothstep(0.65, 0.8, COLOR.r) * (1.0 - smoothstep(0.15, 0.20, COLOR.b));
	ALBEDO = COLOR.rgb;
	ROUGHNESS = mix(0.83, 0.23, glaze);
	CLEARCOAT = glaze * 0.72;
	SPECULAR = mix(0.21, 0.52, glaze);
	NORMAL_MAP = texture(grain, UV * 2.0).rgb;
	NORMAL_MAP_DEPTH = 0.18 * (1.0 - glaze);
	RIM = 0.14 * (1.0 - glaze);
	RIM_TINT = 0.6;
}
