shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Nordic conifer needle & frosted winter twig shader:
// - Subtle alpine mountain breeze sway anchored at trunk via COLOR.a (completely frozen when still).
// - Deep authentic Nordic evergreen needle color modulated by inner-bough AO (COLOR.r),
//   feathered bristling spruce-shoot silhouettes (strictly connected — zero detached specks!),
//   frost/snow tip dusting (COLOR.b), and winter subsurface light scattering (BACKLIGHT).

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform bool use_textures = false;

uniform vec3 base_tint : source_color = vec3(0.024, 0.068, 0.036);
uniform vec3 tip_tint : source_color = vec3(0.056, 0.132, 0.068);
uniform vec3 backlight_tint : source_color = vec3(0.10, 0.22, 0.09);
uniform float base_roughness = 0.62;
uniform float sway_strength = 0.10;
uniform float needle_density = 32.0;
uniform bool is_twig = false;

uniform float snow_amount = 0.25;
uniform float daylight = 1.0;
uniform float alpenglow = 0.0;
uniform vec3 sun_color : source_color = vec3(1.0, 0.96, 0.90);
uniform vec3 fog_color : source_color = vec3(0.74, 0.82, 0.92);
uniform bool still = false;
uniform bool low_detail = false;

varying vec3 v_world_pos;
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
		float weight = clamp(COLOR.a, 0.0, 1.0) * smoothstep(0.35, 3.8, abs(VERTEX.y));
		float phase = wp.x * 0.24 + wp.z * 0.29 + INSTANCE_CUSTOM.x * 6.283185;
		float wind = 1.0 + 0.55 * snow_amount;
		float primary = sin(TIME * 0.92 + phase);
		float gust = sin(TIME * 2.15 + wp.x * 0.9 + wp.y * 0.7) * 0.20;
		float amp = sway_strength * wind * weight;
		VERTEX.x += (primary + gust) * amp;
		VERTEX.z += (cos(TIME * 0.78 + phase * 1.12) + gust * 0.65) * amp * 0.72;
		VERTEX.y -= abs(primary) * amp * 0.12;
		wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	}
	v_world_pos = wp.xyz;
}

void fragment() {
	float across = abs(UV.x - 0.5) * 2.0; // 0 at central woody shoot, 1 at outer needle tip
	float along = clamp(UV.y, 0.0, 1.0);

	// Fine bristling spruce needle spray geometry (strictly connected to central stem, zero detached pixels!).
	float asym = step(0.5, UV.x) * 0.37;
	float shoot_phase = along * 5.5 + asym;
	float shoot_t = fract(shoot_phase);
	// Each sub-shoot swells outward diagonally like real Norway spruce lateral needle sprays!
	float shoot_lobe = sin(PI * pow(clamp(shoot_t, 0.0, 1.0), 0.62));
	// Ultra-fine individual pine needles bristling diagonally off each sub-shoot.
	float needle_coord = along * needle_density - across * 4.6 + asym * 2.1;
	float needle_bristle = 0.5 + 0.5 * sin(needle_coord * TAU);
	float fine_tooth = 0.5 + 0.5 * sin((along * needle_density * 2.1 - across * 6.2) * TAU);

	// Distance-aware fade on cutout frequency to prevent distant moire or pixel speckling.
	float cam_dist = length(VERTEX);
	float cut_detail = 1.0 - smoothstep(24.0, 58.0, cam_dist);

	if (is_twig) {
		// Strictly connected slender frosted birch winter twig spray (zero detached fragments).
		float stem = 1.0 - smoothstep(0.05, 0.12, across);
		float side_coord = along * 6.5 - across * 2.0 + asym;
		float side_branch = 1.0 - smoothstep(0.05, 0.16, abs(fract(side_coord) - 0.5));
		float env = 1.0 - smoothstep(0.45, 0.96, across + along * 0.18);
		float mask = max(stem, side_branch * env);
		if (mask < 0.28) {
			discard;
		}
	} else if (!low_detail) {
		// Deeply notched conifer needle-shoot profile: narrow woody core (0.28) + bristling sprays out to 1.0!
		float taper = 1.0 - smoothstep(0.75, 1.0, along) * 0.55;
		float spray_profile = (0.26 + 0.50 * shoot_lobe + 0.24 * needle_bristle * (0.55 + 0.45 * fine_tooth)) * taper;
		float far_profile = (0.58 + 0.32 * shoot_lobe) * taper;
		float limit = mix(far_profile, spray_profile, cut_detail);
		if (across > limit) {
			discard;
		}
	}

	// Per-instance natural Nordic forest hue & value variation (deep spruce <-> blue-spruce <-> dark fir).
	float hue_var = (v_inst.x > 0.001 || v_inst.y > 0.001) ? v_inst.x : 0.5;
	float val_var = (v_inst.y > 0.001) ? (0.72 + 0.42 * v_inst.y) : 1.0;

	vec3 col = mix(base_tint, tip_tint, smoothstep(0.14, 0.92, along));
	col *= mix(vec3(0.82, 0.96, 1.14), vec3(1.12, 1.02, 0.84), hue_var);
	col *= val_var;

	if (use_textures) {
		vec4 tex = texture(albedo_tex, UV);
		col *= mix(vec3(1.0), tex.rgb * 1.45, 0.55);
		if (!low_detail) {
			NORMAL_MAP = vec3(texture(normal_tex, UV).rg, 1.0);
			NORMAL_MAP_DEPTH = 0.65;
		}
	}

	// Fine individual needle micro-contrast & dark woody shoot spine.
	float mottle = low_detail ? 0.5 : vnoise(UV * vec2(11.0, 22.0) + v_world_pos.xz * 0.45);
	float twig_spine = 1.0 - smoothstep(0.02, 0.09, across);
	vec3 twig_col = is_twig ? vec3(0.24, 0.21, 0.19) : vec3(0.09, 0.065, 0.048);
	col = mix(col, twig_col, twig_spine * (is_twig ? 0.80 : (1.0 - along * 0.65) * 0.60));
	// Deep needle shadow grooves between individual pine needles so close-ups look genuinely bristly!
	float groove = mix(0.58, 1.24, needle_bristle * 0.65 + fine_tooth * 0.35);
	col *= mix(0.86 + 0.24 * mottle, groove * (0.78 + 0.38 * mottle), cut_detail);

	// Inner-to-outer bough ambient occlusion from vertex color R!
	float inner_ao = clamp(v_vcol.r, 0.16, 1.0);
	col *= mix(0.36, 1.08, inner_ao);

	// Subtle frost & snow-crystal dusting clinging to outer sunlit needle tips (COLOR.b + snow_amount).
	float frost_w = clamp(v_vcol.b, 0.0, 1.0);
	float tip_frost = smoothstep(0.52 - 0.16 * snow_amount, 0.96, frost_w * 0.68 + along * 0.28 + (mottle - 0.5) * 0.24);
	if (!FRONT_FACING) {
		tip_frost *= 0.18;
	}
	float frost_mask = clamp(tip_frost * (is_twig ? 0.72 : (0.26 + 0.44 * snow_amount)), 0.0, 0.84);
	vec3 frost_col = mix(vec3(0.52, 0.64, 0.82), vec3(0.88, 0.92, 0.98), daylight);
	frost_col = mix(frost_col, frost_col * sun_color, alpenglow * 0.42);
	col = mix(col, frost_col, frost_mask);

	// Distance pale winter atmospheric perspective blending far treeline smoothly into valley mist!
	float haze = smoothstep(55.0, 175.0, cam_dist) * (0.36 + 0.24 * snow_amount);
	col = mix(col, fog_color * mix(0.28, 0.90, daylight), haze);

	// Subtle winter subsurface light scattering through sunlit conifer needle fringes!
	float thin = 0.35 + 0.65 * across * (0.4 + 0.6 * along);
	vec3 warm_sss = mix(backlight_tint, backlight_tint * sun_color * 1.25, alpenglow * 0.65);
	vec3 sss = warm_sss * thin * (0.10 + 0.90 * daylight) * inner_ao * (1.0 - frost_mask * 0.6);

	ALBEDO = max(col, vec3(0.0));
	BACKLIGHT = max(sss * 0.42, vec3(0.0));
	AO = clamp(inner_ao, 0.20, 1.0);
	ROUGHNESS = clamp(mix(base_roughness + 0.14 * mottle, 0.48, frost_mask), 0.28, 0.95);
	SPECULAR = mix(0.20, 0.40, frost_mask) * inner_ao;
	METALLIC = 0.0;
}
