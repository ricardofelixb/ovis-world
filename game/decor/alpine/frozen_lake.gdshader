shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Serene frozen glacial alpine lake shader:
// - Analytical vnoise_grad() ice ripples & frost normals (ZERO 3x finite differences!)
// - Blends frosted snow-crusted shore ice shelves, heavily domain-warped organic hairline
//   crystalline pressure cracks (NEVER regular tiles!), wind-swept snow drifts across ice,
//   and a dark reflective glacial black-ice / cold open-water mirror center.
// - Real-time SSR mountain/forest reflections + sky & aurora borealis mirror (reflections + low_detail).

uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;

uniform float hour = 12.0;
uniform float snow_amount = 0.25;
uniform float daylight = 1.0;
uniform float alpenglow = 0.0;
uniform vec3 sun_direction = vec3(0.32, 0.45, -0.78);
uniform vec3 sun_color : source_color = vec3(1.0, 0.96, 0.90);
uniform vec3 fog_color : source_color = vec3(0.74, 0.82, 0.92);
uniform vec3 sky_tint : source_color = vec3(0.56, 0.72, 0.92);
uniform bool still = false;
uniform bool low_detail = false;
uniform bool reflections = true;
uniform float lake_level = -2.2;

varying vec3 v_world_pos;
varying float v_shore_depth;

float hash21(vec2 p) {
	vec3 q = fract(p.xyx * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

vec2 hash22(vec2 p) {
	vec3 q = fract(p.xyx * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.xx + q.yz) * q.zy);
}

// Analytical value noise returning vec3(value, d/dx, d/dy) from a single 4-corner lookup.
vec3 vnoise_grad(vec2 p) {
	vec2 i = floor(p);
	vec2 u = fract(p);
	vec2 f = u * u * (3.0 - 2.0 * u);
	vec2 df = 6.0 * u * (1.0 - u);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	float k0 = b - a;
	float k1 = c - a;
	float k2 = a - b - c + d;
	return vec3(
		a + k0 * f.x + k1 * f.y + k2 * f.x * f.y,
		(k0 + k2 * f.y) * df.x,
		(k1 + k2 * f.x) * df.y
	);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	for (int i = 0; i < 4; i++) {
		v += a * vnoise_grad(p).x;
		p = rot * p * 2.03 + vec2(13.7, 7.1);
		a *= 0.5;
	}
	return v;
}

// Organic heavily domain-warped crystalline hairline fracture seams (delicate & patchy, NEVER regular tiles!).
float hairline_cracks(vec2 p) {
	vec2 warp = vec2(fbm(p * 1.15 + vec2(2.3, 5.1)), fbm(p * 1.15 + vec2(9.7, 1.4))) - 0.5;
	vec2 q = p + warp * 1.85;
	vec2 n = floor(q);
	vec2 f = fract(q);
	float d1 = 8.0;
	float d2 = 8.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 g = vec2(float(i), float(j));
			vec2 o = hash22(n + g);
			vec2 r = g + 0.08 + 0.84 * o - f;
			float d = dot(r, r);
			if (d < d1) {
				d2 = d1;
				d1 = d;
			} else if (d < d2) {
				d2 = d;
			}
		}
	}
	float edge = sqrt(max(d2, 1e-6)) - sqrt(max(d1, 1e-6));
	float line = 1.0 - smoothstep(0.002, 0.017, edge);
	// Break fracture lines organically into natural pressure-crack patches.
	float patch_mask = smoothstep(0.42, 0.72, fbm(p * 0.85 - vec2(4.1, 8.3)));
	return line * patch_mask;
}

// Screen-space reflection raymarch through opaque scene depth buffer (peaks, spruces, shore rocks).
vec3 lake_reflection(vec3 origin, vec3 ray, mat4 projection, mat4 inverse_proj, vec3 fallback) {
	float view_dist = length(origin);
	float stride = max(0.45, view_dist * 0.016);
	float dist_along = max(0.55, view_dist * 0.022);
	for (int i = 0; i < 20; i++) {
		// From ice 30 m away, the first 18 samples cover shore and trees out to 209 m.
		// Reserve at least 320 + 416 m for the last two to reach the far ridge.
		if (i == 18) {
			stride = max(stride, 320.0);
		}
		dist_along += stride;
		vec3 pos = origin + ray * dist_along;
		vec4 clip = projection * vec4(pos, 1.0);
		if (clip.w <= 0.0 || any(greaterThanEqual(abs(clip.xy), vec2(clip.w)))) {
			break;
		}
		vec2 uv = clip.xy / clip.w * 0.5 + 0.5;
		float depth = textureLod(depth_tex, uv, 0.0).r;
		vec4 hit = inverse_proj * vec4(uv * 2.0 - 1.0, depth, 1.0);
		float hit_z = hit.z / max(abs(hit.w), 1e-5);
		float penetration = hit_z - pos.z;
		// Require meaningful depth separation so grazing rays never self-hit the lake plane.
		if (penetration > 0.08 && hit_z < origin.z - 0.35) {
			float near_t = dist_along - stride;
			for (int j = 0; j < 4; j++) {
				float mid = (near_t + dist_along) * 0.5;
				vec4 sclip = projection * vec4(origin + ray * mid, 1.0);
				vec3 ndc = sclip.xyz / max(abs(sclip.w), 1e-5);
				vec2 mid_uv = ndc.xy * 0.5 + 0.5;
				if (textureLod(depth_tex, mid_uv, 0.0).r > ndc.z) {
					dist_along = mid;
					uv = mid_uv;
				} else {
					near_t = mid;
				}
			}
			float conf = 1.0 - smoothstep(stride * 1.1, stride * 1.1 + 3.2, penetration);
			vec2 margin = min(uv, 1.0 - uv);
			conf *= smoothstep(0.0, 0.07, min(margin.x, margin.y));
			return mix(fallback, textureLod(screen_tex, uv, 0.0).rgb, conf);
		}
		stride *= 1.30;
	}
	return fallback;
}

void vertex() {
	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	v_world_pos = wp.xyz;
	v_shore_depth = clamp(COLOR.r, 0.0, 1.0);
}

void fragment() {
	float t = still ? 0.0 : TIME;
	vec2 wp = v_world_pos.xz;
	float dist = length(wp);

	// Distance-fade high-frequency normal & crack detail so far grazing ice stays silky & speckle-free!
	float detail_fade = 1.0 - smoothstep(22.0, 88.0, dist);
	float mid_fade = 1.0 - smoothstep(45.0, 145.0, dist);

	// Analytical multi-scale frost & subtle glacial micro-ripple gradient (ZERO finite differences!).
	vec3 g_macro = vnoise_grad(wp * 0.10 + vec2(4.2, -2.1));
	vec3 g_mid = vnoise_grad(wp * 0.42 + vec2(t * 0.022, -t * 0.014));
	vec3 g_fine = (low_detail || detail_fade < 0.02) ? vec3(0.5, 0.0, 0.0) : vnoise_grad(wp * 1.8 - vec2(t * 0.036, t * 0.026));

	// Compressed snow clings to shallow ice. Long scoured lanes let the
	// underlying blue ice show through the thinner, windblown powder.
	float drift_noise = fbm(wp * vec2(0.065, 0.24) + vec2(g_macro.x * 0.9, -2.3));
	float depth = v_shore_depth + (drift_noise - 0.5) * 0.35;
	float shore_shelf = 1.0 - smoothstep(0.01, 0.26, depth);
	float mirror_basin = smoothstep(0.06, 0.75, depth);
	vec2 wind = vec2(wp.x, wp.y + 0.14 * wp.x + g_macro.x * 1.45);
	float streak = low_detail ? drift_noise : fbm(wind * vec2(0.35, 0.84) + g_macro.x * 0.42);
	streak = mix(0.48, streak, mid_fade);
	float powder = 0.67 * streak + 0.33 * drift_noise + 0.09 * snow_amount;
	float snow_drift = smoothstep(0.52, 0.78, powder) * (1.0 - 0.56 * mirror_basin);
	float snow_cover = max(shore_shelf, snow_drift);

	// Delicate subsurface crystalline hairline pressure cracks in near/mid clear ice (distance-faded to prevent aliasing!).
	float crack_mask = 0.0;
	if (!low_detail && snow_cover < 0.80 && detail_fade > 0.02) {
		float c_main = hairline_cracks(wp * 0.10);
		float c_fine = hairline_cracks(wp * 0.22 + vec2(17.3, 4.9)) * detail_fade;
		crack_mask = clamp(c_main * 0.72 * mid_fade + c_fine * 0.34, 0.0, 1.0) * (1.0 - snow_cover);
	}

	// Analytical surface normal: glassy calm mirror on black-ice, gentle wind-ripple frost on snow drifts!
	vec2 ripple_grad = g_mid.yz * 0.42 * 0.011 * mid_fade + g_fine.yz * 1.8 * 0.005 * detail_fade;
	vec2 drift_grad = g_macro.yz * 0.10 * 0.24 * mid_fade + g_mid.yz * 0.42 * 0.05 * detail_fade;
	vec2 total_grad = mix(ripple_grad, drift_grad, snow_cover);
	total_grad += vec2(crack_mask * 0.022, -crack_mask * 0.018) * detail_fade;
	vec3 world_n = normalize(vec3(-total_grad.x, 1.0, -total_grad.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(world_n, 0.0)).xyz);

	// Deep glacial alpine slate-teal ice & black-ice water palette.
	vec3 deep_day = vec3(0.014, 0.063, 0.112);
	vec3 deep_night = vec3(0.010, 0.024, 0.046);
	vec3 glacial_blue = vec3(0.052, 0.185, 0.235);
	vec3 ice_base = mix(deep_night, deep_day, daylight);
	ice_base = mix(ice_base, glacial_blue * (0.22 + 0.78 * daylight), (1.0 - mirror_basin) * 0.52);

	// Crisp subtle frosty white-blue hairline pressure crack glints inside the clear ice.
	vec3 crack_col = mix(vec3(0.28, 0.44, 0.62), vec3(0.84, 0.92, 0.99), daylight);
	ice_base = mix(ice_base, crack_col, crack_mask * 0.42);

	// Frosted snow-crusted shore shelves & wind-blown snow drifts across the lake.
	vec3 snow_day = mix(vec3(0.18, 0.29, 0.41), vec3(0.56, 0.67, 0.74), streak);
	vec3 snow_night = vec3(0.24, 0.34, 0.50);
	vec3 snow_col = mix(snow_night, snow_day, daylight);
	snow_col = mix(snow_col, snow_col * sun_color, alpenglow * 0.45);
	vec3 surface_albedo = mix(ice_base, snow_col, snow_cover);
	vec3 scatter = vec3(0.025, 0.048, 0.086) * alpenglow;

	// Sky, mountain & graceful night aurora borealis reflection!
	vec3 refl_view = reflect(-VIEW, NORMAL);
	vec3 refl_world = normalize((INV_VIEW_MATRIX * vec4(refl_view, 0.0)).xyz);

	vec3 sky_low = mix(vec3(0.024, 0.048, 0.098), fog_color, daylight);
	vec3 sky_high = mix(vec3(0.010, 0.024, 0.062), sky_tint, daylight);
	vec3 sky_refl = mix(sky_low, sky_high, smoothstep(0.0, 0.52, max(refl_world.y, 0.0)));
	sky_refl = mix(sky_refl, sun_color * 0.92, alpenglow * (1.0 - smoothstep(0.0, 0.35, max(refl_world.y, 0.0))) * 0.62);

	// Soft broken mirror reflection of the emerald-teal-violet aurora aligned with the valley saddle.
	float night_aurora = (1.0 - smoothstep(0.04, 0.25, daylight)) * (1.0 - snow_amount * 0.45);
	vec3 aurora = vec3(0.0);
	if (night_aurora > 0.01 && refl_world.z < -0.05) {
		float au_x = refl_world.x * 2.8 + total_grad.x * 6.5 + sin(t * 0.10 + refl_world.z * 2.2) * 0.18;
		float r1 = (au_x - 0.10) * 1.65;
		float r2 = (au_x + 0.34) * 2.10;
		float ribbon1 = exp(-(r1 * r1));
		float ribbon2 = exp(-(r2 * r2)) * 0.50;
		float alt = smoothstep(0.13, 0.23, refl_world.y) * (1.0 - smoothstep(0.34, 0.58, refl_world.y));
		float fold_field = fbm(vec2(au_x * 5.8 + total_grad.y * 5.0, refl_world.y * 1.4 - t * 0.04));
		float shimmer = vnoise_grad(vec2(au_x * 18.0 + total_grad.x * 12.0 + t * 0.16, refl_world.y * 2.8 - t * 0.06)).x;
		float streaks = smoothstep(0.36, 0.80, fold_field) * (0.28 + 0.72 * smoothstep(0.32, 0.78, shimmer));
		vec3 aurora_col = mix(vec3(0.16, 0.88, 0.54), vec3(0.50, 0.28, 0.80), smoothstep(0.16, 0.44, refl_world.y));
		aurora = aurora_col * (ribbon1 + ribbon2) * alt * streaks * night_aurora * 0.52;
	}

	vec3 reflected_col = sky_refl;
	if (reflections && !low_detail && refl_world.y > 0.005 && snow_cover < 0.88) {
		reflected_col = lake_reflection(VERTEX, refl_view, PROJECTION_MATRIX, INV_PROJECTION_MATRIX, sky_refl);
	}

	// The additive curtains are absent from the opaque depth pass.
	reflected_col += aurora;

	// Physically grounded Fresnel reflection: calm glass mirror on black-ice, matte snow on drifts!
	float grazing = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	// Diffuse scattering from trapped frost softens the reflection in patches.
	float frost = smoothstep(0.28, 0.65, drift_noise);
	float fresnel_ice = (0.10 + 0.74 * pow(max(grazing, 1e-6), 3.0)) * (1.0 - 0.44 * frost);
	float fresnel = fresnel_ice * (1.0 - snow_cover * 0.88) * (0.62 + 0.38 * mirror_basin);

	float far_haze = smoothstep(115.0, 215.0, dist) * (0.12 + 0.32 * snow_amount);
	vec3 final_albedo = mix(surface_albedo * (1.0 - fresnel * 0.72), fog_color, far_haze);

	RADIANCE = vec4(0.0, 0.0, 0.0, 1.0 - snow_cover * 0.85);
	EMISSION = scatter + max(reflected_col * vec3(0.67, 0.90, 1.0) * fresnel * (1.0 - far_haze * 0.50), vec3(0.0));
	ALBEDO = max(final_albedo, vec3(0.0));
	ROUGHNESS = mix(mix(0.04, 0.14, 1.0 - mirror_basin) + crack_mask * 0.10 + frost * 0.18, 0.70, snow_cover);
	SPECULAR = mix(0.68, 0.30, snow_cover);
	METALLIC = 0.0;
}
