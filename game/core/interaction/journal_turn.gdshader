shader_type canvas_item;

// A leaf rotates around the gutter, bowing more at the loose lower corner.
uniform float progress;
uniform float direction;
void fragment() {
	float lift = sin(progress * PI);
	float x = (UV.x - 0.5) * direction;
	float angle = progress * PI + (UV.y - 0.5) * lift * 0.55;
	float reach = cos(angle) * 0.48;
	float along = x / (reach + 0.00001);
	float bow = lift * sin(clamp(along, 0.0, 1.0) * 2.6);
	float height = 0.47 + 0.045 * bow;
	float fade = smoothstep(0.0, 0.1, lift);
	vec4 sheet = vec4(0.17, 0.1, 0.05, 0.28 * exp(-abs(x - reach) * 16.0) * lift);
	if (along >= 0.0 && along <= 1.0 && abs(UV.y - 0.5) < height) {
		float shade = 0.94 - 0.14 * lift + 0.21 * bow - 0.14 * exp(-along * 13.0);
		sheet = vec4(vec3(1.0, 0.95, 0.84) * shade, fade);
	}
	COLOR = sheet;
}
