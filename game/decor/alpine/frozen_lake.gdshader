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
	float stride = 0.38;
	float dist_along = 0.25;
	for (int i = 0; i < 18; i++) {
		dist_along += stride;
		vec3 pos = origin + ray * dist_along;
		vec4 clip = projection * vec4(pos, 1.0);
		if (clip.w <= 0.0 || any(greaterThanEqual(abs(clip.xy), vec2(clip.w)))) {
			break;
		}
		vec2 uv = clip.xy / clip.w * 0.5 + 0.5;
		float depth = textureLod(depth_tex, uv, 0.0).r;
		vec4 hit = inverse_proj * vec4(uv * 2.0 - 1.0, depth, 1.0);
		float penetration = hit.z / max(abs(hit.w), 1e-5) - pos.z;
		if (penetration > 0.0) {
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
			float conf = 1.0 - smoothstep(stride, stride + 2.4, penetration);
			vec2 margin = min(uv, 1.0 - uv);
			conf *= smoothstep(0.0, 0.06, min(margin.x, margin.y));
			return mix(fallback, textureLod(screen_tex, uv, 0.0).rgb, conf);
		}
		stride *= 1.28;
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

	// Analytical multi-scale frost & subtle glacial micro-ripple gradient (ZERO finite differences!).
	vec3 g_macro = vnoise_grad(wp * 0.12 + vec2(4.2, -2.1));
	vec3 g_mid = vnoise_grad(wp * 0.55 + vec2(t * 0.028, -t * 0.018));
	vec3 g_fine = low_detail ? vec3(0.5, 0.0, 0.0) : vnoise_grad(wp * 2.2 - vec2(t * 0.045, t * 0.032));

	// Organic snow-crusted frozen ice shelves along shallow banks + wind-swept snow ribbons across the lake,
	// parting cleanly around a calm reflective dark glacial black-ice / cold open-water mirror channel!
	float drift_noise = fbm(wp * vec2(0.042, 0.095) + vec2(g_macro.x * 1.6, -2.3));
	float shore_shelf = 1.0 - smoothstep(0.10, 0.48, v_shore_depth + (drift_noise - 0.5) * 0.30);

	// Calm mirror glacial black-ice / melt channel spanning the central vista (Z = -22..-105, X = -26..+24).
	vec2 center_d = vec2((wp.x + 1.0) / 28.0, (wp.y + 62.0) / 46.0);
	float mirror_basin = 1.0 - smoothstep(0.42, 1.02, length(center_d) + (drift_noise - 0.5) * 0.38);

	// Wind-swept powdery snow drifts blown across the ice!
	float snow_drift = smoothstep(0.52 - 0.16 * snow_amount, 0.74 - 0.10 * snow_amount, drift_noise)
		* (1.0 - mirror_basin * 0.80);
	float snow_cover = clamp(max(shore_shelf * 0.94, snow_drift), 0.0, 1.0);

	// Delicate subsurface crystalline hairline pressure cracks in clear ice!
	float crack_mask = 0.0;
	if (!low_detail && snow_cover < 0.82) {
		float c_main = hairline_cracks(wp * 0.11);
		float c_fine = hairline_cracks(wp * 0.27 + vec2(17.3, 4.9));
		crack_mask = clamp(c_main * 0.82 + c_fine * 0.38, 0.0, 1.0) * (1.0 - snow_cover);
	}

	// Analytical surface normal: glassy calm mirror on black-ice, subtle wind-ripple frost on snow drifts!
	vec2 ripple_grad = g_mid.yz * 0.55 * 0.016 + g_fine.yz * 2.2 * 0.009;
	vec2 drift_grad = g_macro.yz * 0.12 * 0.34 + g_mid.yz * 0.55 * 0.08;
	vec2 total_grad = mix(ripple_grad, drift_grad, snow_cover);
	total_grad += vec2(crack_mask * 0.04, -crack_mask * 0.03);
	vec3 world_n = normalize(vec3(-total_grad.x, 1.0, -total_grad.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(world_n, 0.0)).xyz);

	// Deep glacial alpine slate-teal ice & black-ice water palette.
	vec3 deep_day = vec3(0.052, 0.105, 0.155);
	vec3 deep_night = vec3(0.010, 0.022, 0.042);
	vec3 glacial_blue = vec3(0.15, 0.27, 0.36);
	vec3 ice_base = mix(deep_night, deep_day, daylight);
	ice_base = mix(ice_base, glacial_blue * (0.20 + 0.80 * daylight), (1.0 - mirror_basin) * 0.58);

	// Crisp subtle frosty white-blue hairline pressure crack glints inside the clear ice.
	vec3 crack_col = mix(vec3(0.28, 0.44, 0.62), vec3(0.84, 0.92, 0.99), daylight);
	ice_base = mix(ice_base, crack_col, crack_mask * 0.48);

	// Frosted snow-crusted shore shelves & wind-blown snow drifts across the lake.
	vec3 snow_day = vec3(0.86, 0.91, 0.97);
	vec3 snow_night = vec3(0.26, 0.36, 0.52);
	vec3 snow_col = mix(snow_night, snow_day, daylight);
	snow_col = mix(snow_col, snow_col * sun_color, alpenglow * 0.45);
	vec3 surface_albedo = mix(ice_base, snow_col, snow_cover);

	// Sky, mountain & subtle night aurora borealis reflection!
	vec3 refl_view = reflect(-VIEW, NORMAL);
	vec3 refl_world = normalize((INV_VIEW_MATRIX * vec4(refl_view, 0.0)).xyz);

	vec3 sky_low = mix(vec3(0.025, 0.052, 0.102), fog_color, daylight);
	vec3 sky_high = mix(vec3(0.012, 0.026, 0.064), sky_tint, daylight);
	vec3 sky_refl = mix(sky_low, sky_high, smoothstep(0.0, 0.52, max(refl_world.y, 0.0)));
	sky_refl = mix(sky_refl, sun_color * 0.90, alpenglow * (1.0 - smoothstep(0.0, 0.35, max(refl_world.y, 0.0))) * 0.62);

	// Graceful reflected emerald-teal-violet aurora ribbons shimmering on the dark night ice!
	float night_aurora = (1.0 - smoothstep(0.04, 0.25, daylight)) * (1.0 - snow_amount * 0.45);
	if (night_aurora > 0.01 && refl_world.z < -0.05) {
		float au_x = refl_world.x * 2.4 + sin(t * 0.12 + refl_world.z * 2.5) * 0.38;
		float r1 = (au_x - 0.12) * 1.45;
		float r2 = (au_x + 0.42) * 1.80;
		float ribbon1 = exp(-(r1 * r1));
		float ribbon2 = exp(-(r2 * r2)) * 0.65;
		float alt = smoothstep(0.04, 0.22, refl_world.y) * (1.0 - smoothstep(0.26, 0.60, refl_world.y));
		float rays = 0.62 + 0.38 * sin(au_x * 18.0 + t * 0.35);
		vec3 aurora_col = mix(vec3(0.18, 0.84, 0.54), vec3(0.46, 0.28, 0.72), smoothstep(0.16, 0.45, refl_world.y));
		sky_refl += aurora_col * (ribbon1 + ribbon2) * alt * rays * night_aurora * 0.52;
	}

	vec3 reflected_col = sky_refl;
	if (reflections && !low_detail && refl_world.y > -0.02 && snow_cover < 0.90) {
		reflected_col = lake_reflection(VERTEX, refl_view, PROJECTION_MATRIX, INV_PROJECTION_MATRIX, sky_refl);
	}

	// Physically grounded Fresnel reflection: calm glass mirror on black-ice, matte snow on drifts!
	float grazing = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fresnel_ice = 0.10 + 0.85 * pow(max(grazing, 0.0), 3.0);
	float fresnel = fresnel_ice * (1.0 - snow_cover * 0.88) * (0.58 + 0.42 * mirror_basin);

	float far_haze = smoothstep(88.0, 185.0, dist) * (0.36 + 0.24 * snow_amount);
	vec3 final_albedo = mix(surface_albedo * (1.0 - fresnel * 0.74), fog_color, far_haze);

	RADIANCE = vec4(0.0, 0.0, 0.0, 1.0 - snow_cover * 0.85);
	EMISSION = max(reflected_col * fresnel * (1.0 - far_haze * 0.55), vec3(0.0));
	ALBEDO = max(final_albedo, vec3(0.0));
	ROUGHNESS = mix(mix(0.06, 0.16, 1.0 - mirror_basin) + crack_mask * 0.12, 0.68, snow_cover);
	SPECULAR = mix(0.66, 0.32, snow_cover);
	METALLIC = 0.0;
}
