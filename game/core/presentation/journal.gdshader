shader_type spatial;

// Pebbled hide, with burnished edges and a recessed seam inside the gilt rule.
uniform vec4 dye : source_color;
uniform vec2 dimensions = vec2(0.216, 0.288);
uniform sampler2D grain : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D mottle : repeat_enable, filter_linear_mipmap_anisotropic;

void fragment() {
	vec2 uv = UV * dimensions / 0.216;
	float variation = texture(mottle, uv * 0.35).r;
	float edge = min(min(UV.x, 1.0 - UV.x) * dimensions.x, min(UV.y, 1.0 - UV.y) * dimensions.y);
	float crease = 1.0 - smoothstep(0.0002, 0.0014, abs(edge - 0.017));
	float wear = 1.0 - smoothstep(0.0, 0.006, edge);
	ALBEDO = dye.rgb * (0.6 + variation * 0.85 + wear * 0.65 - crease * 0.32);
	ROUGHNESS = 0.45 + variation * 0.18 - wear * 0.12;
	NORMAL_MAP = texture(grain, uv).rgb;
	NORMAL_MAP_DEPTH = 0.7;
}
