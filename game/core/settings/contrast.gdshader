shader_type canvas_item;

uniform sampler2D terminal : hint_screen_texture, repeat_disable, filter_nearest;

void fragment() {
	vec3 ink = texture(terminal, SCREEN_UV).rgb;
	COLOR = vec4(smoothstep(vec3(0.12), vec3(0.72), ink), 1.0);
}
