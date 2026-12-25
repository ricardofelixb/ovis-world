shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D depth_tex : hint_depth_texture, filter_linear_mipmap, repeat_disable;

uniform float rain = 0.0;
uniform float daylight = 1.0;
uniform float dusk = 0.0;
uniform float cloud = 0.0;
uniform bool still = false;
uniform bool low_detail = false;
uniform float flow_speed = 1.45;
uniform float stream_density = 1.0;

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
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p = p * vec2(2.05, 1.92) + vec2(5.7, 11.3);
		a *= 0.5;
	}
	return v;
}

void vertex() {
	float t = still ? 0.0 : TIME;
	// Subtle billowing water-curtain undulation down the drop.
	float wave = sin(UV.y * 10.0 - t * 6.5 + UV.x * 5.0) * 0.08 * sin(UV.y * PI);
	VERTEX += NORMAL * wave;
}

void fragment() {
	float t = still ? 0.0 : TIME;
	float spd = flow_speed * (1.0 + 0.25 * rain);

	// Two overlapping vertically streaming aerated whitewater layers.
	vec2 uv_fast = vec2(UV.x * 4.5, UV.y * 3.2 - t * spd * 1.18);
	vec2 uv_mid = vec2(UV.x * 8.2 + 1.7, UV.y * 5.4 - t * spd * 0.86);
	float streak_a = fbm(uv_fast);
	float streak_b = low_detail ? streak_a : fbm(uv_mid + vec2(streak_a * 0.42, 0.0));
	float ribbons = smoothstep(0.24, 0.78, streak_a * 0.62 + streak_b * 0.56);

	// Fine lacy mist droplets on outer flanks of the water veil.
	float edge_x = sin(clamp(UV.x, 0.0, 1.0) * PI);
	float edge_feather = smoothstep(0.04, 0.42, edge_x + (streak_b - 0.5) * 0.32);

	// Top rock-lip break foam, mid-ledge turbulent break bands, and bottom plunge-pool boil!
	float top_lip = smoothstep(0.0, 0.05, UV.y) * (1.0 - smoothstep(0.04, 0.22, UV.y));
	float d_mid1 = (UV.y - 0.36) / 0.09;
	float d_mid2 = (UV.y - 0.68) / 0.11;
	float mid_break = exp(-(d_mid1 * d_mid1)) * 0.55 + exp(-(d_mid2 * d_mid2)) * 0.42;
	float bottom_boil = smoothstep(0.72, 0.94, UV.y);

	float foam = clamp(ribbons * 0.82 + top_lip * 0.65 + mid_break * (0.45 + 0.55 * streak_b) + bottom_boil * 0.88, 0.0, 1.0);

	// Translucent emerald-turquoise water core transitioning into bright oxygenated whitewater.
	vec3 core_day = vec3(0.22, 0.54, 0.52);
	vec3 foam_day = vec3(0.90, 0.96, 0.96);
	vec3 foam_dusk = vec3(0.98, 0.84, 0.72);
	vec3 foam_night = vec3(0.20, 0.28, 0.35);

	vec3 core_col = mix(vec3(0.04, 0.11, 0.14), core_day, daylight);
	vec3 white_col = mix(foam_night, mix(foam_day, foam_dusk, dusk * 0.58), daylight);
	white_col = mix(white_col, white_col * 0.78, cloud * 0.45);
	vec3 col = mix(core_col, white_col, smoothstep(0.22, 0.78, foam));

	// Soft depth fade where waterfall enters rock crevices or the plunge pool.
	float depth_fade = 1.0;
	float raw_depth = texture(depth_tex, SCREEN_UV).x;
	if (raw_depth > 0.0001 && raw_depth < 0.9999) {
		vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, raw_depth);
		vec4 view_pos = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
		float inv_w = 1.0 / (abs(view_pos.w) > 1e-5 ? view_pos.w : 1.0);
		float diff = -(view_pos.z * inv_w) - (-VERTEX.z);
		if (diff > -0.25 && diff < 20.0) {
			depth_fade = smoothstep(-0.08, 0.65, diff);
		}
	}

	// Organic broken top lip edge + soft aerated bottom plunge transition into pool boil & mist.
	float top_noise = streak_a * 0.10;
	float bot_noise = streak_b * 0.08;
	float top_fade = smoothstep(0.0 + top_noise, 0.11 + top_noise, UV.y);
	float bot_fade = 1.0 - smoothstep(0.84 - bot_noise, 1.0, UV.y);
	float alpha = edge_feather * top_fade * bot_fade * depth_fade * mix(0.42, 0.94, foam) * stream_density;

	ALBEDO = max(col, vec3(0.0));
	// Gentle sunlit mist luminance so aerated spray glows cleanly without clipping.
	EMISSION = col * (0.10 * daylight + 0.05 * (1.0 - daylight)) * foam;
	ROUGHNESS = mix(0.18, 0.58, foam);
	SPECULAR = 0.45;
	ALPHA = clamp(alpha, 0.0, 0.95);
}
