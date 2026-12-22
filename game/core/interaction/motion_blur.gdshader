shader_type canvas_item;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;
uniform mat3 shutter_basis = mat3(1.0);
uniform vec2 tan_half_fov = vec2(1.49, 0.839);
uniform float max_uv_blur = 0.028;

float gradient_noise(vec2 pixel) {
	return fract(52.9829189 * fract(dot(pixel, vec2(0.06711056, 0.00583715))));
}

void fragment() {
	vec2 ndc = vec2(SCREEN_UV.x * 2.0 - 1.0, 1.0 - SCREEN_UV.y * 2.0);
	vec3 cur_dir = vec3(ndc * tan_half_fov, -1.0);
	vec3 prev_dir = shutter_basis * cur_dir;
	float inv_z = 1.0 / max(-prev_dir.z, 0.001);
	vec2 prev_ndc = (prev_dir.xy * inv_z) / tan_half_fov;
	vec2 prev_uv = vec2(prev_ndc.x * 0.5 + 0.5, 0.5 - prev_ndc.y * 0.5);
	vec2 velocity = SCREEN_UV - prev_uv;
	float speed = length(velocity);
	if (speed < 0.0004) {
		COLOR = texture(screen_texture, SCREEN_UV);
	} else {
		if (speed > max_uv_blur) {
			velocity *= max_uv_blur / speed;
		}
		const int SAMPLES = 13;
		float jitter = (gradient_noise(FRAGCOORD.xy) - 0.5) * (0.75 / float(SAMPLES));
		vec4 accum = vec4(0.0);
		float weight_sum = 0.0;
		for (int i = 0; i < SAMPLES; i++) {
			float t = (float(i) / float(SAMPLES - 1) - 0.5) + jitter;
			float w = 1.0 - 0.55 * abs(t * 2.0);
			vec2 uv = clamp(SCREEN_UV + velocity * t, vec2(0.0), vec2(1.0));
			accum += texture(screen_texture, uv) * w;
			weight_sum += w;
		}
		COLOR = vec4((accum / weight_sum).rgb, 1.0);
	}
}
