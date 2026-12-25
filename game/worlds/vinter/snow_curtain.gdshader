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
	float wind = sin(t * 0.65 + uv.y * 2.4) * 0.035;
	vec2 p = vec2((uv.x + wind + uv.y * 0.14) * cols, uv.y * rows - t * speed);
	vec2 cell = floor(p);
	float jitter = hash21(vec2(cell.x, cols));
	p.y += jitter * 17.0;
	cell = floor(p);
	float id = hash21(vec2(cell.x * 1.19, cell.y * 1.67));
	if (id < threshold) {
		return 0.0;
	}
	vec2 f = fract(p);
	vec2 center = vec2(
		0.22 + 0.56 * hash21(cell + vec2(3.1, 7.7)),
		0.22 + 0.56 * hash21(cell + vec2(9.4, 2.3))
	);
	// Account for cell aspect ratio so flakes stay soft circular crystals.
	vec2 delta = (f - center) * vec2(1.0, rows / max(cols, 1.0) * 6.5);
	float d = length(delta);
	float soft = 1.0 - smoothstep(0.0, radius, d);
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
	float s = flake_layer(UV, t, 1.55, 62.0, 9.0, 0.48, 0.28);
	if (!low_detail) {
		s += flake_layer(UV + vec2(0.31, 0.17), t, 2.15, 110.0, 14.0, 0.54, 0.23) * 0.72;
	}
	float edge_fade = smoothstep(0.0, 0.08, UV.y) * (1.0 - smoothstep(0.86, 1.0, UV.y));
	float cam_dist = length(v_world_pos - CAMERA_POSITION_WORLD);
	float near_fade = smoothstep(1.2, 4.0, cam_dist);
	float veil = 0.042 * snow * edge_fade;
	float alpha = clamp((s * 0.56 * snow + veil) * edge_fade * (0.50 + 0.50 * near_fade), 0.0, 0.52);

	vec3 col_day = vec3(0.90, 0.94, 0.99);
	vec3 col_dusk = vec3(0.96, 0.74, 0.64);
	vec3 col_night = vec3(0.42, 0.54, 0.72);
	vec3 tint = mix(col_night, mix(col_day, col_dusk, dusk * 0.55), daylight);
	// Warm amber cabin interior spill kissing close snowflakes outside the glass at night.
	tint += vec3(0.38, 0.24, 0.11) * (1.0 - daylight) * (0.28 + 0.38 * glint);

	ALBEDO = tint * (0.82 + 0.36 * glint * s);
	ALPHA = alpha;
}
