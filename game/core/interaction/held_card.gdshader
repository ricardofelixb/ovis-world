shader_type canvas_item;

// The office stays in view behind a picked-up card, softer and darker.
uniform sampler2D office : hint_screen_texture, filter_linear_mipmap;
uniform float amount = 1.0;

void fragment() {
	float falloff = smoothstep(0.18, 0.71, distance(SCREEN_UV, vec2(0.5)));
	vec3 room = textureLod(office, SCREEN_UV, (2.6 + falloff) * amount).rgb;
	COLOR = vec4(room * (1.0 - (0.38 + 0.28 * falloff) * amount), 1.0);
}
