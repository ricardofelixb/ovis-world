shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, fog_disabled;

// Graceful, photorealistic undulating aurora borealis curtains sweeping across the northern alpine night sky.
// Fades in smoothly ONLY at night (daylight < 0.25), luminous yet atmospheric (never garish neon!),
// with flowing vertical geomagnetic ray striations and emerald -> teal -> soft amethyst-violet altitude transition.

uniform float daylight = 1.0;
uniform float snow_amount = 0.0;
uniform float intensity = 1.0;
uniform float curtain_seed = 0.0;
uniform bool still = false;
uniform bool low_detail = false;

varying vec2 v_uv;
varying vec3 v_world_pos;

float hash21(vec2 p) {
	vec3 q = fract(p.xyx * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = smoothstep(vec2(0.0), vec2(1.0), fract(p));
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x),
		f.y
	);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * vnoise(p);
		p = p * 2.04 + vec2(7.3, 11.9);
		a *= 0.5;
	}
	return v;
}

void vertex() {
	v_uv = UV;
	float t = still ? 0.0 : TIME;
	float fold = sin(UV.x * 7.2 + t * 0.14 + curtain_seed * 4.3) * 12.0
		+ cos(UV.x * 13.5 - t * 0.09 + curtain_seed * 2.7) * 5.2;
	VERTEX.z += fold * (0.45 + 0.55 * UV.y);
	VERTEX.y += sin(UV.x * 4.8 + t * 0.11 + curtain_seed) * 7.5 * (0.4 + 0.6 * UV.y);
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float night_vis = 1.0 - smoothstep(0.04, 0.25, daylight);
	float weather_vis = 1.0 - smoothstep(0.35, 1.0, snow_amount) * 0.62;
	float master = night_vis * weather_vis * intensity;
	if (master <= 0.002) {
		discard;
	}

	float t = still ? 0.0 : TIME;
	float u = v_uv.x;
	float v = v_uv.y;

	// Smooth horizontal fade at curtain ends.
	float edge_x = smoothstep(0.0, 0.18, u) * (1.0 - smoothstep(0.82, 1.0, u));

	// Undulating luminous lower ribbon border sweeping gracefully across the peaks.
	float base_wave = 0.06 + 0.14 * fbm(vec2(u * 2.8 + t * 0.04 + curtain_seed, curtain_seed * 2.1));
	float v_rel = clamp((v - base_wave) / max(1.0 - base_wave, 0.15), 0.0, 1.0);
	float lower_edge = smoothstep(0.0, 0.12, v - base_wave);
	float upper_fade = pow(max(1.0 - v_rel, 0.0), 1.85);
	float vertical_env = lower_edge * upper_fade;

	// Flowing vertical geomagnetic ray striations drifting gently along the ribbon folds.
	float drift_u = u * 8.5 + sin(t * 0.09 + u * 4.5 + curtain_seed) * 0.35;
	float ray_broad = fbm(vec2(drift_u, v_rel * 0.38 - t * 0.035));
	float ray_fine = low_detail ? 0.65 : vnoise(vec2(u * 38.0 + t * 0.22 + curtain_seed * 5.0, v_rel * 0.9));
	float rays = smoothstep(0.20, 0.84, ray_broad * 0.72 + ray_fine * 0.38);

	// Sweeping luminous sky pockets creating graceful photographic ribbons.
	float arc_pocket = smoothstep(0.14, 0.82, fbm(vec2(u * 2.2 - t * 0.028 + curtain_seed * 3.1, 1.7)));

	// Authentic oxygen-557.7nm emerald-green lower glow -> soft cyan-teal -> delicate nitrogen amethyst-violet top!
	vec3 emerald_core = vec3(0.24, 0.90, 0.58);
	vec3 teal_mid = vec3(0.20, 0.68, 0.72);
	vec3 violet_top = vec3(0.64, 0.34, 0.90);
	vec3 col = mix(emerald_core, teal_mid, smoothstep(0.12, 0.44, v_rel));
	col = mix(col, violet_top, smoothstep(0.34, 0.78, v_rel) * 0.92);

	float rim_boost = exp(-v_rel * 7.2) * 0.82;
	float glow = edge_x * vertical_env * (0.34 + 0.66 * rays) * (0.42 + 0.58 * arc_pocket) * (1.0 + rim_boost);

	// Luminous, ethereal, photographic night aurora (subtle translucent veil, never flat neon!).
	float strength = glow * master * 1.18;
	ALBEDO = max(col * strength, vec3(0.0));
	ALPHA = clamp(strength, 0.0, 0.92);
}
