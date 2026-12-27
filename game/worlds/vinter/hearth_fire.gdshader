shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, fog_disabled;

// Volumetric-feeling animated Nordic hearth & cast-iron wood-stove flame shader.
// Multi-octave upward-advected turbulence creates warm roaring tongues and rising sparks
// while pausing cleanly when still (reduced_motion).

uniform float intensity = 1.0;
uniform float seed_offset = 0.0;
uniform bool still = false;
uniform bool open_air = false;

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
	float sway = sin(t * 3.4 + y * 5.6 + seed_offset * 6.28) * 0.13 * y
		+ cos(t * 5.2 - y * 8.0 + seed_offset * 3.14) * 0.06 * y;
	float nx = x + sway;

	// Tapered organic flame tongue envelope kept neatly inside the charred split logs.
	float width = mix(0.72, 0.08, pow(max(y, 1e-6), 0.78));

	// Upward-advected FBM turbulence carving distinct licking flame tendrils.
	vec2 p1 = vec2(nx * 3.2 + seed_offset * 4.1, y * 3.4 - t * 2.55);
	vec2 p2 = vec2(nx * 6.4 - seed_offset * 2.7, y * 6.0 - t * 4.05);
	float turb = fbm(p1) * 0.62 + fbm(p2) * 0.38;

	// In the open bowl, the cross-draft bends and breaks the tips above the logs.
	if (open_air) {
		nx += y * (0.24 + 1.15 * (turb - 0.5));
		width *= 1.22;
		turb = 0.44 + (turb - 0.44) * 1.95;
	}
	float side_dist = abs(nx) / max(width, 0.05);

	// Crisp carved tongues rising gracefully above the charred logs without solid triangle cards.
	float vert = pow(max(1.0 - y, 1e-6), 0.55);
	float radial = 1.0 - smoothstep(0.08, 0.96, side_dist);
	float field = radial * vert + (turb - 0.44) * (0.58 + 0.44 * y);
	float flame = smoothstep(0.20 + y * 0.26, 0.62 + y * 0.18, field);

	// Compact glowing amber heart nestled right above the split logs.
	float core = (1.0 - smoothstep(0.0, 0.48, side_dist)) * (1.0 - smoothstep(0.02, 0.46, y))
		* (0.55 + 0.45 * turb);

	// Soft edge guard so quad borders never clip visibly.
	float edge_guard = smoothstep(0.0, 0.14, UV.x) * (1.0 - smoothstep(0.86, 1.0, UV.x))
		* smoothstep(0.0, 0.10, y) * (1.0 - smoothstep(0.84, 1.0, y));
	float base_glow = (1.0 - smoothstep(0.0, 0.24, y)) * (1.0 - smoothstep(0.22, 0.76, abs(x))) * 0.44;

	float density = clamp((flame * 0.92 + core * 0.52 + base_glow) * edge_guard, 0.0, 1.0);

	// Subtle rising golden ember sparks inside the firebox draft.
	vec2 sp_uv = vec2(UV.x * 12.0 + seed_offset * 3.3, y * 7.5 - t * 2.1);
	vec2 sp_cell = floor(sp_uv);
	vec2 sp_f = fract(sp_uv) - 0.5;
	float sp_id = hash21(sp_cell);
	float spark = 0.0;
	if (sp_id > 0.90) {
		float d = length(sp_f);
		spark = (1.0 - smoothstep(0.02, 0.15, d)) * smoothstep(0.22, 0.48, y) * (1.0 - smoothstep(0.76, 0.96, y))
			* (1.0 - smoothstep(0.32, 0.80, abs(x)));
	}

	// Rich physical blackbody curve: deep crimson tips -> vibrant burnt orange -> warm golden amber heart.
	vec3 col_tip = vec3(0.74, 0.08, 0.006);
	vec3 col_mid = vec3(1.56, 0.42, 0.028);
	vec3 col_core = vec3(2.15, 1.12, 0.24);
	vec3 fire_col = mix(col_tip, col_mid, smoothstep(0.08, 0.52, density));
	fire_col = mix(fire_col, col_core, smoothstep(0.54, 0.92, density + core * 0.36));

	float flicker = 0.93 + 0.07 * sin(t * 9.3 + seed_offset * 5.0) * cos(t * 5.7 + seed_offset * 2.1);
	// Controlled additive energy (~52% lower than original) so flames glow vividly against soot fireback without white blowout.
	vec3 final_col = (fire_col * pow(max(density, 1e-6), 1.08) * 0.78 + vec3(1.65, 0.68, 0.12) * spark * 0.62) * intensity * flicker;
	if (max(final_col.r, max(final_col.g, final_col.b)) <= 0.004) {
		discard;
	}
	// A card viewed edge-on from a chair should dissolve, not leave a bright line.
	if (open_air) {
		final_col *= smoothstep(0.04, 0.37, abs(dot(NORMAL, VIEW))) * vec3(1.3, 0.87, 0.62);
	}
	ALBEDO = final_col;
	ALPHA = 1.0;
}
