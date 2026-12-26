shader_type spatial;
render_mode blend_mix, unshaded, cull_disabled, depth_draw_never, fog_disabled;

// Delicate diagonal Mediterranean coastal squall rain curtains outside panoramic glazing.

uniform float rain = 0.0;
uniform float daylight = 1.0;
uniform float dusk = 0.0;
uniform float glint = 0.65;
uniform bool still = false;
uniform bool low_detail = false;

varying vec3 v_world_pos;

float hash21(vec2 p) {
	vec3 q = fract(p.xyx * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float streak_layer(vec2 uv, float t, float speed, float cols, float rows, float threshold, float width_px) {
	vec2 p = vec2(uv.x * cols, uv.y * rows + t * speed);
	float col = floor(p.x);
	float jitter = hash21(vec2(col, cols));
	p.y += jitter * 23.0;
	float row = floor(p.y);
	float id = hash21(vec2(col * 1.13, row * 1.71));
	if (id < threshold) {
		return 0.0;
	}
	vec2 f = fract(p);
	float x_center = 0.15 + 0.70 * hash21(vec2(col + 3.1, row + 7.7));
	float dx = abs(f.x - x_center);
	float thread = 1.0 - smoothstep(0.0, width_px, dx);
	float head_len = 0.24 + 0.46 * hash21(vec2(col + 11.3, row + 2.9));
	float tail = smoothstep(0.0, 0.14, f.y) * (1.0 - smoothstep(head_len * 0.45, head_len, f.y));
	return thread * tail * ((id - threshold) / (1.0 - threshold));
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (rain <= 0.005) {
		discard;
	}
	float t = still ? 0.0 : TIME;
	// Gentle maritime wind slant across the terrace pergola eaves.
	vec2 uv = vec2(UV.x + UV.y * 0.09, UV.y);
	float s = streak_layer(uv, t, 5.8, 92.0, 5.6, 0.56, 0.052);
	if (!low_detail) {
		s += streak_layer(uv + vec2(0.21, 0.37), t, 8.2, 156.0, 8.2, 0.62, 0.044) * 0.62;
	}
	float edge_fade = smoothstep(0.0, 0.08, UV.y) * (1.0 - smoothstep(0.84, 1.0, UV.y));
	float cam_dist = length(v_world_pos - CAMERA_POSITION_WORLD);
	float near_fade = smoothstep(1.2, 4.0, cam_dist);
	float veil = 0.032 * rain * edge_fade;
	float alpha = clamp((s * 0.30 * rain + veil) * edge_fade * (0.45 + 0.55 * near_fade), 0.0, 0.32);

	vec3 col_day = vec3(0.78, 0.86, 0.92);
	vec3 col_dusk = vec3(0.94, 0.72, 0.58);
	vec3 col_night = vec3(0.32, 0.46, 0.66);
	vec3 tint = mix(col_night, mix(col_day, col_dusk, dusk * 0.55), daylight);
	// Warm terrace lantern & alabaster pendant glint catching the rain threads at night.
	tint += vec3(0.38, 0.26, 0.14) * (1.0 - daylight) * (0.28 + 0.38 * glint);

	ALBEDO = tint * (0.76 + 0.40 * glint * s);
	ALPHA = alpha;
}
