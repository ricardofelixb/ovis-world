shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Animated Mediterranean cypress, umbrella stone pine & coastal olive foliage shader:
// - Coastal sea breeze vertex sway anchored via COLOR.a (completely frozen when still).
// - foliage_kind: 0 = Italian Cypress feathery scale plumes, 1 = Umbrella Stone Pine needle sprays,
//   2 = Silvery-sage Mediterranean Olive lance-leaf clusters.
// - Strictly connected organic silhouettes (zero detached specks!), inner-crown AO (COLOR.r),
//   warm Mediterranean sun backlighting (BACKLIGHT), rain sheen & coastal blue aerial haze.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform bool use_textures = false;

uniform int foliage_kind = 0;
uniform vec3 base_tint : source_color = vec3(0.042, 0.092, 0.048);
uniform vec3 tip_tint : source_color = vec3(0.115, 0.195, 0.095);
uniform vec3 backlight_tint : source_color = vec3(0.18, 0.30, 0.12);
uniform float base_roughness = 0.60;
uniform float sway_strength = 0.11;

uniform float rain_amount = 0.0;
uniform float daylight = 1.0;
uniform float golden_hour = 0.0;
uniform vec3 sun_color : source_color = vec3(1.0, 0.96, 0.88);
uniform vec3 fog_color : source_color = vec3(0.76, 0.85, 0.94);
uniform bool still = false;
uniform bool low_detail = false;

varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec4 v_inst;
varying vec4 v_vcol;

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

void vertex() {
	v_inst = INSTANCE_CUSTOM;
	v_vcol = COLOR;
	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);

	if (!still && sway_strength > 0.001) {
		float weight = clamp(COLOR.a, 0.0, 1.0);
		float phase = wp.x * 0.21 + wp.z * 0.27 + INSTANCE_CUSTOM.x * 6.283185;
		float breeze = 1.0 + 0.65 * rain_amount;
		float primary = sin(TIME * 1.05 + phase);
		float gust = sin(TIME * 2.35 + wp.x * 0.8 + wp.y * 0.65) * 0.22;
		float amp = sway_strength * breeze * weight;
		VERTEX.x += (primary + gust) * amp;
		VERTEX.z += (cos(TIME * 0.88 + phase * 1.15) + gust * 0.65) * amp * 0.74;
		VERTEX.y -= abs(primary) * amp * 0.10;
		wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	}
	v_world_pos = wp.xyz;
	v_world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	float across = abs(UV.x - 0.5) * 2.0;
	float along = clamp(UV.y, 0.0, 1.0);
	float cam_dist = length(v_world_pos - CAMERA_POSITION_WORLD);
	float cut_detail = 1.0 - smoothstep(32.0, 96.0, cam_dist);

	float asym = step(0.5, UV.x) * 0.37;
	float detail_wave = 0.5;

	if (!low_detail) {
		float taper = 1.0 - smoothstep(0.74, 1.0, along) * 0.54;
		float limit = 0.85 * taper;
		if (foliage_kind == 0) {
			// Italian Cypress: lush overlapping feathery scale-tuft flame silhouette (dense, fine serrated edge)
			float tuft_t = fract(along * 6.0 + asym);
			float tuft_lobe = sin(PI * pow(max(clamp(tuft_t, 0.0, 1.0), 1e-6), 0.58));
			detail_wave = 0.5 + 0.5 * sin((along * 26.0 - across * 3.8 + asym * 1.9) * TAU);
			float near_lim = (0.36 + 0.44 * tuft_lobe + 0.20 * detail_wave) * taper;
			float far_lim = (0.64 + 0.28 * tuft_lobe) * taper;
			limit = mix(far_lim, near_lim, cut_detail);
		} else if (foliage_kind == 1) {
			// Mediterranean Umbrella Stone Pine: organic noise-warped tufted pine needle clusters (zero stripe banding!)
			float organic_n = vnoise(UV * vec2(9.0, 16.0) + v_world_pos.xz * 0.65);
			float shoot_t = fract(along * 4.4 + asym + (organic_n - 0.5) * 0.32);
			float shoot_lobe = sin(PI * pow(max(clamp(shoot_t, 0.0, 1.0), 1e-6), 0.62));
			float fine_tuft = vnoise(UV * vec2(22.0, 34.0) + vec2(asym * 7.0, v_world_pos.y * 0.5));
			detail_wave = mix(organic_n, fine_tuft, 0.55);
			float near_lim = (0.34 + 0.40 * shoot_lobe + 0.26 * detail_wave) * taper;
			float far_lim = (0.62 + 0.30 * shoot_lobe) * taper;
			limit = mix(far_lim, near_lim, cut_detail);
		} else if (foliage_kind == 2) {
			// Mediterranean Olive / Rosemary Maquis: paired slender lance-shaped leaves along woody twig!
			float leaf_t = fract(along * 5.5 + asym * 0.5);
			float leaf_lobe = sin(PI * pow(max(clamp(leaf_t, 0.0, 1.0), 1e-6), 0.72));
			detail_wave = leaf_lobe;
			float stem = 0.14;
			float near_lim = max(stem, (0.20 + 0.76 * leaf_lobe) * taper);
			float far_lim = (0.56 + 0.34 * leaf_lobe) * taper;
			limit = mix(far_lim, near_lim, cut_detail);
		} else if (foliage_kind == 3) {
			// Bougainvillea dark-green ovate vine leaf clusters
			float organic_n = vnoise(UV * vec2(8.0, 14.0) + v_world_pos.xz * 0.8);
			float leaf_t = fract(along * 4.2 + asym + (organic_n - 0.5) * 0.25);
			float leaf_lobe = sin(PI * pow(max(clamp(leaf_t, 0.0, 1.0), 1e-6), 0.65));
			detail_wave = mix(leaf_lobe, organic_n, 0.45);
			float near_lim = (0.26 + 0.68 * leaf_lobe) * taper;
			float far_lim = (0.60 + 0.32 * leaf_lobe) * taper;
			limit = mix(far_lim, near_lim, cut_detail);
		} else {
			// Bougainvillea vibrant magenta-crimson papery blossom bract clusters!
			float petal_n = vnoise(UV * vec2(11.0, 18.0) + v_world_pos.xz * 1.15);
			float bract_t = fract(along * 4.8 + asym * 0.85 + (petal_n - 0.5) * 0.35);
			float bract_lobe = sin(PI * pow(max(clamp(bract_t, 0.0, 1.0), 1e-6), 0.56));
			detail_wave = mix(bract_lobe, petal_n, 0.52);
			float near_lim = (0.28 + 0.54 * bract_lobe + 0.18 * petal_n) * taper;
			float far_lim = (0.62 + 0.32 * bract_lobe) * taper;
			limit = mix(far_lim, near_lim, cut_detail);
		}
		if (across > limit) {
			discard;
		}
	}

	float hue_var = (v_inst.x > 0.001 || v_inst.y > 0.001) ? v_inst.x : 0.5;
	float val_var = (v_inst.y > 0.001) ? (0.76 + 0.38 * v_inst.y) : 1.0;

	vec3 col = mix(base_tint, tip_tint, smoothstep(0.14, 0.92, along));
	if (foliage_kind == 4) {
		// Natural Mediterranean bougainvillea variation from deep crimson-fuchsia to luminous sunlit magenta!
		col *= mix(vec3(0.84, 0.78, 0.92), vec3(1.16, 0.96, 1.04), hue_var);
		col *= (0.86 + 0.24 * val_var);
	} else {
		col *= mix(vec3(0.86, 0.96, 1.08), vec3(1.10, 1.03, 0.86), hue_var);
		col *= val_var;
	}

	// Silvery-sage underside glint on Mediterranean olive leaves!
	if (foliage_kind == 2 && !FRONT_FACING) {
		col = mix(col, vec3(0.23, 0.27, 0.17), 0.26);
	}

	if (use_textures) {
		vec4 tex = texture(albedo_tex, UV);
		col *= mix(vec3(1.0), tex.rgb * 1.45, 0.55);
		if (!low_detail) {
			NORMAL_MAP = vec3(texture(normal_tex, UV).rg, 1.0);
			NORMAL_MAP_DEPTH = 0.60;
		}
	}

	float mottle = low_detail ? 0.5 : vnoise(UV * vec2(10.0, 20.0) + v_world_pos.xz * 0.35);
	float stem_mask = (foliage_kind == 4) ? 0.0 : (1.0 - smoothstep(0.02, 0.085, across));
	col = mix(col, vec3(0.16, 0.12, 0.085), stem_mask * (1.0 - along * 0.65) * 0.52);
	col *= mix(0.84 + 0.28 * mottle, (0.70 + 0.48 * detail_wave) * (0.82 + 0.30 * mottle), cut_detail);

	float inner_ao = clamp(v_vcol.r, 0.16, 1.0);
	col *= mix(0.34, 1.06, inner_ao);

	// Sun-warmed upper crown highlights & golden-hour glow
	float sun_tip = clamp(v_vcol.b, 0.0, 1.0);
	col = mix(col, col * mix(vec3(1.0), sun_color * 1.18, 0.55), golden_hour * sun_tip * 0.48);

	// Wet rain darkening & gloss
	col *= mix(1.0, 0.72, rain_amount * 0.65);

	// Soft coastal blue aerial perspective tying distant cliff trees into the Mediterranean horizon!
	float haze = smoothstep(95.0, 320.0, cam_dist) * (0.26 + 0.16 * rain_amount);
	vec3 tree_haze = mix(vec3(0.028, 0.056, 0.118), mix(fog_color, vec3(0.48, 0.66, 0.86), 0.42), daylight);
	col = mix(col, tree_haze, haze);

	float thin = 0.36 + 0.64 * across * (0.4 + 0.6 * along);
	vec3 warm_sss = mix(backlight_tint, backlight_tint * sun_color * 1.30, golden_hour * 0.65);
	vec3 sss = warm_sss * thin * (0.08 + 0.88 * daylight) * inner_ao;

	ALBEDO = max(col, vec3(0.0));
	BACKLIGHT = max(sss * 0.42, vec3(0.0));
	AO = clamp(inner_ao, 0.20, 1.0);
	ROUGHNESS = clamp(mix(base_roughness + 0.14 * mottle, 0.28, rain_amount * 0.65), 0.22, 0.94);
	SPECULAR = mix(0.22, 0.48, rain_amount) * inner_ao;
	METALLIC = 0.0;
}
