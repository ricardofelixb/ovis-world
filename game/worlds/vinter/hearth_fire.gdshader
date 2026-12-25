shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, fog_disabled;

// Volumetric-feeling animated Nordic hearth & cast-iron wood-stove flame shader.
// Multi-octave upward-advected turbulence creates warm roaring tongues and rising sparks
// while pausing cleanly when still (reduced_motion).

uniform float intensity = 1.0;
uniform float seed_offset = 0.0;
uniform bool still = false;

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
	float a = 0.52;
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p = p * 2.08 + vec2(3.7, 5.1);
		a *= 0.48;
	}
	return v;
}

void fragment() {
	if (intensity <= 0.005) {
		discard;
	}
	float t = still ? 1.85 : TIME;
	// UV.y = 0 at base of firebed, UV.y = 1 at top of flame tongues.
	float y = clamp(1.0 - UV.y, 0.0, 1.0);
	float x = UV.x * 2.0 - 1.0;

	// Sway gently from side to side higher up the tongue.
	float sway = sin(t * 3.4 + y * 5.2 + seed_offset * 6.28) * 0.14 * y
		+ cos(t * 5.1 - y * 7.8 + seed_offset * 3.14) * 0.07 * y;
	float nx = x + sway;

	// Multi-tongue tapered flame envelope.
	float width = mix(0.88, 0.14, pow(y, 0.78));
	float side_dist = abs(nx) / max(width, 0.05);

	// Upward-advected FBM turbulence carving licking flame tendrils.
	vec2 p1 = vec2(nx * 2.6 + seed_offset * 4.1, y * 3.2 - t * 2.45);
	vec2 p2 = vec2(nx * 5.4 - seed_offset * 2.7, y * 5.8 - t * 3.85);
	float turb = fbm(p1) * 0.68 + fbm(p2) * 0.32;

	// Shape density: bright cohesive base, dancing tongues upward, tapering out cleanly before quad edges.
	float shape = (1.0 - smoothstep(0.18, 1.05, side_dist)) * (1.0 - smoothstep(0.0, 0.98, y));
	float flame = smoothstep(0.24 + y * 0.44, 0.78 + y * 0.16, shape + (turb - 0.34) * (0.65 + 0.55 * y));

	// Hot incandescent base core near the glowing split logs.
	float core = (1.0 - smoothstep(0.0, 0.52, side_dist)) * (1.0 - smoothstep(0.0, 0.48, y))
		* (0.65 + 0.35 * turb);

	// Soft edge guard so quad borders never clip visibly.
	float edge_guard = smoothstep(0.0, 0.14, UV.x) * (1.0 - smoothstep(0.86, 1.0, UV.x))
		* smoothstep(0.0, 0.12, y) * (1.0 - smoothstep(0.84, 1.0, y));
	float base_glow = (1.0 - smoothstep(0.0, 0.24, y)) * (1.0 - smoothstep(0.30, 0.92, abs(x))) * 0.65;

	float density = clamp((flame * 0.92 + core * 0.75 + base_glow) * edge_guard, 0.0, 1.0);

	// Subtle rising golden ember sparks inside the firebox draft.
	vec2 sp_uv = vec2(UV.x * 11.0 + seed_offset * 3.3, y * 7.0 - t * 2.1);
	vec2 sp_cell = floor(sp_uv);
	vec2 sp_f = fract(sp_uv) - 0.5;
	float sp_id = hash21(sp_cell);
	float spark = 0.0;
	if (sp_id > 0.88) {
		float d = length(sp_f);
		spark = (1.0 - smoothstep(0.02, 0.16, d)) * smoothstep(0.18, 0.45, y) * (1.0 - smoothstep(0.75, 0.96, y))
			* (1.0 - smoothstep(0.35, 0.85, abs(x)));
	}

	// Physical blackbody flame palette: deep crimson tips -> rich amber-orange -> luminous white-gold heart.
	vec3 col_tip = vec3(0.95, 0.18, 0.02);
	vec3 col_mid = vec3(1.85, 0.64, 0.08);
	vec3 col_core = vec3(2.90, 1.85, 0.78);
	vec3 fire_col = mix(col_tip, col_mid, smoothstep(0.12, 0.58, density));
	fire_col = mix(fire_col, col_core, smoothstep(0.55, 0.94, density + core * 0.45));

	float flicker = 0.92 + 0.08 * sin(t * 9.3 + seed_offset * 5.0) * cos(t * 5.7 + seed_offset * 2.1);
	vec3 final_col = (fire_col * density + vec3(2.6, 1.25, 0.30) * spark * 0.85) * intensity * flicker;
	float alpha = clamp((density * 0.88 + spark * 0.65) * intensity, 0.0, 0.95);
	if (alpha <= 0.004) {
		discard;
	}
	ALBEDO = final_col;
	ALPHA = alpha;
}
