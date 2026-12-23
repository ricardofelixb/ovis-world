shader_type canvas_item;

// The office stays in view behind a picked-up card, softer and darker.
uniform sampler2D office : hint_screen_texture, filter_linear_mipmap;
uniform float amount = 1.0;

void fragment() {
	COLOR = vec4(textureLod(office, SCREEN_UV, 2.2 * amount).rgb * (1.0 - 0.5 * amount), 1.0);
}
