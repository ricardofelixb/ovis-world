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
	float fold = sin(UV.x * 6.4 + t * 0.12 + curtain_seed * 4.3) * 14.0
		+ cos(UV.x * 12.8 - t * 0.08 + curtain_seed * 2.7) * 6.0;
	VERTEX.z += fold * (0.40 + 0.60 * UV.y);
	VERTEX.y += sin(UV.x * 4.2 + t * 0.09 + curtain_seed) * 6.0 * (0.35 + 0.65 * UV.y);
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

	// Smooth horizontal fade at curtain ends so ribbons float organically inside the valley sky saddle.
	float edge_x = smoothstep(0.0, 0.20, u) * (1.0 - smoothstep(0.80, 1.0, u));

	// Undulating luminous lower ribbon border sweeping gracefully across the valley saddle.
	float base_wave = 0.08 + 0.26 * fbm(vec2(u * 2.6 + t * 0.03 + curtain_seed, curtain_seed * 2.1));
	float v_rel = clamp((v - base_wave) / max(1.0 - base_wave, 0.15), 0.0, 1.0);
	float lower_edge = smoothstep(0.0, 0.055, v - base_wave);
	float upper_fade = pow(max(1.0 - v_rel, 1e-6), 2.75);
	float vertical_env = lower_edge * upper_fade;

	// Crisp pleated vertical geomagnetic ray striations (high-contrast silky folds, zero flat sheets!).
	float fold_warp = fbm(vec2(u * 4.2 - t * 0.025 + curtain_seed * 1.9, 0.6));
	float drift_u = u * 16.0 + (fold_warp - 0.5) * 2.8 + sin(t * 0.08 + u * 6.5 + curtain_seed) * 0.35;
	float ray_broad = fbm(vec2(drift_u, v_rel * 0.10 - t * 0.025));
	float ray_mid = vnoise(vec2(u * 40.0 + fold_warp * 4.5 + t * 0.14 + curtain_seed * 3.0, v_rel * 0.16));
	float ray_fine = low_detail ? 0.55 : vnoise(vec2(u * 88.0 + t * 0.20 + curtain_seed * 7.0, v_rel * 0.24));
	float ray_comb = ray_broad * 0.40 + ray_mid * 0.38 + ray_fine * 0.28;
	float rays = smoothstep(0.38, 0.86, ray_comb);
	float ray_sheen = 0.18 + 0.82 * pow(max(rays, 1e-6), 1.85);

	// Distinct ribbon fold pockets leaving clear starry dark-navy gaps between curtain arcs!
	float ribbon_pockets = smoothstep(0.36, 0.80, fbm(vec2(u * 3.1 - t * 0.02 + curtain_seed * 3.1, 1.7 + v_rel * 0.10)));

	// Authentic oxygen-557.7nm emerald lower curtain -> silky cyan-teal -> translucent amethyst-violet upper veil.
	vec3 emerald_core = vec3(0.16, 0.96, 0.52);
	vec3 teal_mid = vec3(0.12, 0.72, 0.74);
	vec3 violet_top = vec3(0.60, 0.26, 0.90);
	vec3 col = mix(emerald_core, teal_mid, smoothstep(0.08, 0.34, v_rel));
	col = mix(col, violet_top, smoothstep(0.28, 0.72, v_rel) * 0.90);

	// Razor-silky luminous lower-edge filament tapering smoothly into sheer vertical ray wisps.
	float rim_boost = exp(-v_rel * 12.5) * 1.35;
	float glow = edge_x * vertical_env * ray_sheen * (0.32 + 0.68 * ribbon_pockets) * (1.0 + rim_boost);

	// Linear additive blending (render_mode blend_add = ALBEDO * ALPHA + DST):
	// avoid multiplying strength into both ALBEDO and ALPHA so faint vertical ray striations stay crisp.
	float strength = glow * master * 0.58;
	ALBEDO = max(col * strength, vec3(0.0));
	ALPHA = 1.0;
}
