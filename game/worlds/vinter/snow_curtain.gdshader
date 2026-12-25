shader_type spatial;
render_mode blend_mix, unshaded, cull_disabled, depth_draw_never, fog_disabled;

// Close panoramic window snowfall veil during alpine snowstorms.
// Soft drifting crystal flakes in crosswind gusts, catching cool sky by day,
// alpenglow at golden hour, and warm interior cabin light at night.

uniform float snow = 0.0;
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

float flake_layer(vec2 uv, float t, float speed, float cols, float rows, float threshold, float radius) {
	// Curtain geometry maps 1.0 UV.x -> 8.3333 m (u_max = span * 0.12) and 1.0 UV.y -> 5.85 m.
	// Use world-proportional cell aspect ratio so every snowflake stays a soft round crystal.
	float y_scale = (5.85 / max(rows, 1.0)) / (8.3333 / max(cols, 1.0));
	float drift = sin(t * 0.55 + uv.y * 3.1) * 0.012 + uv.y * 0.025;
	vec2 p = vec2((uv.x + drift) * cols, uv.y * rows - t * speed);
	vec2 cell = floor(p);
	float jitter = hash21(vec2(cell.x, cols));
	p.y += jitter * 17.0;
	cell = floor(p);
	float id = hash21(vec2(cell.x * 1.19, cell.y * 1.67));
	if (id < threshold) {
		return 0.0;
	}
	vec2 f = fract(p);
	float phase = hash21(cell + vec2(5.2, 1.9)) * 6.2831;
	float flutter = sin(t * 1.35 + phase) * 0.08;
	vec2 center = vec2(
		clamp(0.24 + 0.52 * hash21(cell + vec2(3.1, 7.7)) + flutter, 0.16, 0.84),
		0.24 + 0.52 * hash21(cell + vec2(9.4, 2.3))
	);
	vec2 delta = (f - center) * vec2(1.0, y_scale);
	float d = length(delta);
	float size_var = radius * (0.58 + 0.52 * hash21(cell + vec2(13.7, 4.1)));
	float soft = 1.0 - smoothstep(size_var * 0.18, size_var, d);
	return soft * soft * ((id - threshold) / (1.0 - threshold));
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (snow <= 0.005) {
		discard;
	}
	float t = still ? 0.0 : TIME;
	// Square world-space cells (rows = cols * 0.702) across three soft depth layers.
	float s = flake_layer(UV, t, 1.65, 42.0, 29.5, 0.62, 0.22);
	s += flake_layer(UV + vec2(0.31, 0.17), t, 2.25, 68.0, 47.7, 0.62, 0.20) * 0.78;
	if (!low_detail) {
		s += flake_layer(UV + vec2(0.67, 0.43), t, 2.85, 102.0, 71.6, 0.60, 0.19) * 0.55;
	}
	float edge_fade = smoothstep(0.0, 0.08, UV.y) * (1.0 - smoothstep(0.86, 1.0, UV.y));
	float cam_dist = length(v_world_pos - CAMERA_POSITION_WORLD);
	float near_fade = smoothstep(1.2, 4.0, cam_dist);
	float veil = 0.032 * snow * edge_fade;
	float alpha = clamp((s * 0.78 * snow + veil) * edge_fade * (0.54 + 0.46 * near_fade), 0.0, 0.64);

	vec3 col_day = vec3(0.90, 0.94, 0.99);
	vec3 col_dusk = vec3(0.96, 0.74, 0.64);
	vec3 col_night = vec3(0.42, 0.54, 0.72);
	vec3 tint = mix(col_night, mix(col_day, col_dusk, dusk * 0.55), daylight);
	// Warm amber cabin interior spill kissing close snowflakes outside the glass at night.
	tint += vec3(0.38, 0.24, 0.11) * (1.0 - daylight) * (0.28 + 0.38 * glint);

	ALBEDO = tint * (0.82 + 0.36 * glint * s);
	ALPHA = alpha;
}
