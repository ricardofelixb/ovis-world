shader_type spatial;

// Idle monitor glass. Viewport textures have no mipmaps, so a far or oblique
// monitor would alias text. Average the texel footprint instead.
uniform sampler2D card : source_color, filter_linear, repeat_disable;
uniform vec3 base : source_color = vec3(0.006, 0.008, 0.009);
uniform float energy = 1.25;

void fragment() {
	vec2 size = vec2(textureSize(card, 0));
	vec2 dx = dFdx(UV);
	vec2 dy = dFdy(UV);
	// Texels covered by this pixel along each screen axis, capped at 6 taps.
	vec2 taps = clamp(ceil(vec2(length(dx * size), length(dy * size))), vec2(1.0), vec2(6.0));
	vec3 sum = vec3(0.0);
	for (float i = 0.0; i < taps.x; i += 1.0) {
		for (float j = 0.0; j < taps.y; j += 1.0) {
			vec2 offset = dx * ((i + 0.5) / taps.x - 0.5) + dy * ((j + 0.5) / taps.y - 0.5);
			sum += texture(card, UV + offset).rgb;
		}
	}
	ALBEDO = base;
	METALLIC = 0.0;
	SPECULAR = 0.10;
	ROUGHNESS = 0.43;
	CLEARCOAT = 0.075;
	CLEARCOAT_ROUGHNESS = 0.44;
	EMISSION = sum / (taps.x * taps.y) * energy;
}
