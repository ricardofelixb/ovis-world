shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Hyper-realistic shallow Mediterranean infinity reflection pool shader for Villa/InfinityWater:
// - Dual rotated analytical vnoise_grad capillary wind ripples (zero screen-door noise, zero NaN).
// - Crisp dual-layer Voronoi & wave-refracted sunlit caustics projected onto the submerged
//   honed pale limestone basin floor via depth-guarded screen refraction.
// - Physically grounded Schlick Fresnel reflecting sky, villa architecture, sun/moon sparkles,
//   warm bronze terrace-lantern amber trails at dusk/night, and live SSR reflections.
// - Soft luminous meniscus highlight along all three recessed basin limestone coping rims.
// - Respects reduced_motion (still), live reflections toggle, low_detail, and day/night mood.

uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;

uniform float daylight = 1.0;
uniform float golden_hour = 0.0;
uniform float rain_amount = 0.0;
uniform float lantern_glow = 0.0;
uniform vec3 sun_direction = vec3(0.35, 0.58, -0.74);
uniform vec3 moon_direction = vec3(0.175, 0.195, -0.965);
uniform vec3 sun_color : source_color = vec3(1.0, 0.96, 0.88);
uniform vec3 sky_tint : source_color = vec3(0.38, 0.66, 0.92);
uniform vec3 fog_color : source_color = vec3(0.82, 0.89, 0.94);
uniform bool still = false;
uniform bool reflections = true;
uniform bool low_detail = false;

varying vec3 v_world_pos;

float hash21(vec2 p) {
	vec3 q = fract(p.xyx * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

vec2 hash22(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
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

vec3 ripple_octave(vec2 p, vec2 dir, float freq, float speed, float t) {
	vec2 perp = vec2(-dir.y, dir.x);
	vec2 q = vec2(dot(p, dir) * freq + t * speed, dot(p, perp) * freq * 0.64);
	vec3 ng = vnoise_grad(q);
	vec2 grad_xz = dir * (ng.y * freq) + perp * (ng.z * freq * 0.64);
	return vec3(ng.x - 0.5, grad_xz.x, grad_xz.y);
}

// Crisp cellular Voronoi ridge network for shallow turquoise resort-pool floor caustics.
float voronoi_caustic(vec2 p, float t) {
	vec2 n = floor(p);
	vec2 f = fract(p);
	float d1 = 8.0;
	float d2 = 8.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 g = vec2(float(i), float(j));
			vec2 o = hash22(n + g);
			o = 0.5 + 0.42 * sin(t * 1.15 + 6.28318 * o);
			vec2 r = g + o - f;
			float dist = dot(r, r);
			if (dist < d1) {
				d2 = d1;
				d1 = dist;
			} else if (dist < d2) {
				d2 = dist;
			}
		}
	}
	float edge = sqrt(max(d2, 1e-6)) - sqrt(max(d1, 1e-6));
	return pow(max(1.0 - smoothstep(0.0, 0.24, edge), 1e-6), 2.1);
}

// Analytical distance in metres from nearest limestone coping edge across the 3 recessed pool basins.
float basin_edge_distance(vec2 xz) {
	float dz = min(abs(xz.y - (-10.62)), abs(xz.y - (-9.72)));
	float dx = 10.0;
	if (xz.x < -4.0) {
		dx = min(abs(xz.x - (-28.75)), abs(xz.x - (-5.25)));
	} else if (xz.x < 4.0) {
		dx = min(abs(xz.x - (-2.94)), abs(xz.x - 2.94));
	} else {
		dx = min(abs(xz.x - 5.25), abs(xz.x - 16.45));
	}
	return min(dx, dz);
}

// Short-range high-precision screen-space reflection for terrace architecture, loungers & lanterns.
vec3 pool_ssr(vec3 origin, vec3 ray, mat4 projection, mat4 inverse_proj, vec3 fallback) {
	float stride = 0.085;
	float dist_along = 0.06;
	for (int i = 0; i < 20; i++) {
		dist_along += stride;
		vec3 pos = origin + ray * dist_along;
		vec4 clip = projection * vec4(pos, 1.0);
		if (clip.w <= 0.0 || any(greaterThanEqual(abs(clip.xy), vec2(clip.w)))) {
			break;
		}
		vec2 uv = clip.xy / clip.w * 0.5 + 0.5;
		float depth = textureLod(depth_tex, uv, 0.0).r;
		if (depth <= 0.0001) {
			stride *= 1.15;
			continue;
		}
		vec4 hit = inverse_proj * vec4(uv * 2.0 - 1.0, depth, 1.0);
		float hit_z = hit.z / max(abs(hit.w), 1e-5);
		float penetration = hit_z - pos.z;
		if (penetration > 0.018 && hit_z < origin.z - 0.04) {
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
			float max_thick = min(stride * 1.45, 2.2);
			float conf = 1.0 - smoothstep(max_thick * 0.45, max_thick + 0.45, penetration);
			vec2 margin = min(uv, 1.0 - uv);
			conf *= smoothstep(0.0, 0.06, min(margin.x, margin.y));
			return mix(fallback, textureLod(screen_tex, uv, 0.0).rgb, clamp(conf, 0.0, 1.0));
		}
		stride *= 1.15;
	}
	return fallback;
}

// Warm golden-amber lantern reflection shimmer across the pool at dusk & night.
float terrace_lantern_reflection(vec2 wp, vec2 wave_grad, float t) {
	// Exact X,Z coordinates of cheek-wall and resort floor lanterns bordering the 3 basins.
	vec2 lanterns[8] = vec2[8](
		vec2(-3.30, -9.35),
		vec2(3.30, -9.35),
		vec2(-6.15, -8.22),
		vec2(6.15, -8.22),
		vec2(-10.95, -8.22),
		vec2(10.95, -8.22),
		vec2(-29.22, -8.85),
		vec2(16.92, -8.85)
	);
	float shimmer_n = 0.55 + 0.45 * vnoise_grad(wp * 4.8 + wave_grad * 14.0 + vec2(t * 0.6, -t * 0.45)).x;
	float acc = 0.0;
	for (int i = 0; i < 8; i++) {
		vec2 d = wp - lanterns[i];
		// Stretch the trails seaward across the wider limestone apron.
		d.y *= 0.65;
		float dist2 = dot(d, d);
		float falloff = exp(-dist2 * 0.34);
		acc += falloff;
	}
	return clamp(acc * shimmer_n, 0.0, 1.35);
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float t = still ? 0.0 : TIME;
	vec2 wp = v_world_pos.xz;
	float cam_dist = length(v_world_pos - CAMERA_POSITION_WORLD);
	float detail_fade = 1.0 - smoothstep(14.0, 38.0, cam_dist);

	// Calm luxury-resort capillary breeze ripples (3 non-harmonic rotated octaves).
	float breeze = 1.0 + 0.85 * rain_amount;
	vec3 r1 = ripple_octave(wp, normalize(vec2(0.84, 0.54)), 2.25, 0.72, t);
	vec3 r2 = ripple_octave(wp + vec2(5.7, -3.4), normalize(vec2(-0.58, 0.81)), 4.65, 1.08, t);
	vec3 r3 = (!low_detail && detail_fade > 0.01)
		? ripple_octave(wp + vec2(-9.1, 6.2), normalize(vec2(0.32, -0.95)), 10.4, 1.55, t)
		: vec3(0.0);

	// Gentle concentric raindrop micro-rings during coastal squalls.
	vec2 rain_grad = vec2(0.0);
	if (!low_detail && rain_amount > 0.02 && detail_fade > 0.05) {
		vec2 cell_p = wp * 3.4;
		vec2 ci = floor(cell_p);
		vec2 cf = fract(cell_p) - 0.5;
		float phase = fract(t * 1.65 + hash21(ci));
		float rad = length(cf);
		float ring = sin((rad - phase * 0.48) * 34.0) * exp(-rad * 7.5) * (1.0 - phase) * smoothstep(0.02, 0.08, rad);
		vec2 dir_r = cf / max(rad, 1e-4);
		rain_grad = dir_r * ring * rain_amount * 0.045 * detail_fade;
	}

	vec2 wave_grad = (r1.yz * 0.016 + r2.yz * 0.012 + r3.yz * (0.0065 * detail_fade)) * breeze + rain_grad;

	// Subtle capillary meniscus tilt near limestone coping rim.
	float edge_d = basin_edge_distance(wp);
	float meniscus = 1.0 - smoothstep(0.0, 0.055, edge_d);
	float rim_sparkle = meniscus * (0.48 + 0.52 * sin(wp.x * 11.0 + wp.y * 9.0 + t * 2.1 + r1.x * 5.0));

	vec3 world_n = normalize(vec3(-wave_grad.x, 1.0, -wave_grad.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(world_n, 0.0)).xyz);

	// Dual-layer animated Voronoi + wave caustics dancing on the recessed pale limestone floor.
	float caust = 0.0;
	if (!low_detail) {
		vec2 c_uv = wp * 2.65 + wave_grad * 4.8;
		float c_a = voronoi_caustic(c_uv + vec2(t * 0.16, -t * 0.11), t);
		float c_b = voronoi_caustic(c_uv * 1.42 + vec2(-t * 0.13, t * 0.18) + vec2(3.1, -4.7), t * 0.85);
		float c_wave = pow(max(0.5 + 0.5 * sin(wp.x * 9.5 + wp.y * 7.2 + t * 1.6 + r1.x * 4.5), 1e-6), 4.0);
		caust = clamp(c_a * 0.72 + c_b * 0.48 + c_wave * 0.22, 0.0, 1.35) * (0.35 + 0.65 * detail_fade);
	}

	// Depth-guarded screen refraction of the real submerged honed limestone basin floor (10cm below!).
	vec3 shallow_day = vec3(0.055, 0.45, 0.52);
	vec3 shallow_night = vec3(0.014, 0.072, 0.108);
	vec3 water_tint = mix(shallow_night, shallow_day, daylight);
	water_tint = mix(water_tint, water_tint * vec3(1.12, 0.90, 0.82), golden_hour * 0.42);

	vec3 floor_col = mix(vec3(0.06, 0.12, 0.17), vec3(0.62, 0.74, 0.72), daylight);
	vec2 refr_uv = clamp(SCREEN_UV + wave_grad * 0.42, vec2(0.002), vec2(0.998));
	float refr_depth = textureLod(depth_tex, refr_uv, 0.0).r;
	float col_depth_m = 0.12;
	if (refr_depth > 0.0001) {
		vec4 rview = INV_PROJECTION_MATRIX * vec4(refr_uv * 2.0 - 1.0, refr_depth, 1.0);
		float rz = rview.z / max(abs(rview.w), 1e-5);
		if (rz < VERTEX.z - 0.015) {
			floor_col = textureLod(screen_tex, refr_uv, 0.0).rgb;
			float ray_thick = clamp(VERTEX.z - rz, 0.02, 0.85);
			float view_down = max(abs(normalize(CAMERA_POSITION_WORLD - v_world_pos).y), 0.18);
			col_depth_m = clamp(ray_thick * view_down, 0.05, 0.35);
		}
	}

	// Physically grounded shallow turquoise Beer-Lambert absorption + bright floor caustics.
	vec3 beer = exp(-col_depth_m * vec3(7.4, 1.85, 1.32));
	vec3 caustic_day = mix(vec3(0.62, 0.96, 0.96), sun_color, 0.32) * caust * 0.54 * daylight * (1.0 - rain_amount * 0.55);
	vec3 refracted = floor_col * beer + caustic_day;
	// Blend clear refracted limestone bottom with crystal resort-turquoise body color.
	vec3 water_body = mix(refracted, water_tint, mix(0.44, 0.34, daylight));

	// Warm lantern glow tinting shallow water right beside bronze terrace lanterns at night.
	float l_pool = terrace_lantern_reflection(wp, wave_grad, t);
	vec3 lantern_amber = vec3(1.0, 0.64, 0.26);
	water_body += lantern_amber * l_pool * lantern_glow * (0.14 + 0.18 * caust);

	// --- Realistic Sky, Sun/Moon Sparkle, Lantern & Live SSR Reflections ---
	vec3 refl_view = reflect(-VIEW, NORMAL);
	vec3 refl_world = normalize((INV_VIEW_MATRIX * vec4(refl_view, 0.0)).xyz);

	vec3 day_sky_low = mix(sky_tint, fog_color, 0.58) * 0.72;
	vec3 day_sky_high = sky_tint * 0.62;
	vec3 night_sky_low = vec3(0.024, 0.056, 0.120);
	vec3 night_sky_high = vec3(0.010, 0.026, 0.068);
	vec3 sky_refl = mix(
		mix(night_sky_low, day_sky_low, daylight),
		mix(night_sky_high, day_sky_high, daylight),
		smoothstep(0.0, 0.52, max(refl_world.y, 0.0))
	);
	sky_refl = mix(sky_refl, sun_color * 0.66, golden_hour * (1.0 - smoothstep(0.0, 0.36, max(refl_world.y, 0.0))) * 0.68);

	// Crisp faceted micro-sparkle from sun by day and crescent moon at night (no giant specular blob!).
	vec3 s_dir = normalize(sun_direction);
	float s_align = max(dot(refl_world, s_dir), 0.0);
	float sparkle_mask = smoothstep(0.46, 0.88, vnoise_grad(wp * 7.5 + wave_grad * 24.0 + vec2(t * 0.8, -t * 0.6)).x);
	float sun_glint = pow(max(s_align, 1e-6), 420.0) * (0.45 + 1.45 * sparkle_mask) * daylight * (1.0 - rain_amount * 0.75);
	sky_refl += sun_color * sun_glint * 1.85;

	float night_w = 1.0 - smoothstep(0.06, 0.36, daylight);
	if (night_w > 0.01) {
		vec3 m_dir = normalize(moon_direction);
		float m_align = max(dot(refl_world, m_dir), 0.0);
		float moon_glint = pow(max(m_align, 1e-6), 190.0) * (0.40 + 0.90 * sparkle_mask) * night_w * (1.0 - rain_amount * 0.65);
		sky_refl += vec3(0.76, 0.86, 1.0) * moon_glint * 1.10;
	}
	// Warm amber lantern reflection ripples at night.
	sky_refl += lantern_amber * l_pool * lantern_glow * 0.52;

	vec3 reflected = sky_refl;
	if (reflections && !low_detail && refl_world.y > -0.08) {
		reflected = pool_ssr(VERTEX, refl_view, PROJECTION_MATRIX, INV_PROJECTION_MATRIX, sky_refl);
	}

	// Physically grounded Schlick Fresnel: steeper look-down reveals turquoise limestone + caustics;
	// grazing view across the infinity edge reveals mirror-like sky, architecture & lantern reflections!
	float ndotv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fresnel = 0.032 + 0.84 * pow(max(1.0 - ndotv, 1e-6), 4.0);

	// Delicate translucent white meniscus rim sparkle kissing the honed limestone coping.
	vec3 rim_col = mix(vec3(0.28, 0.42, 0.56), vec3(0.86, 0.94, 0.96), daylight);
	vec3 meniscus_emit = rim_col * rim_sparkle * (0.14 + 0.22 * daylight);

	vec3 final_albedo = water_body * (1.0 - fresnel * 0.58);
	vec3 final_emit = reflected * fresnel + meniscus_emit;
	// Retain a trace of the blue sky and lantern glints at a seated angle.
	final_emit += night_w * (night_sky_low * 0.14 + lantern_amber * l_pool * lantern_glow * 0.045);

	RADIANCE = vec4(0.0, 0.0, 0.0, 1.0);
	ALBEDO = max(final_albedo, vec3(0.0));
	EMISSION = max(final_emit, vec3(0.0));
	ROUGHNESS = clamp(mix(0.11, 0.075, daylight) + 0.08 * rain_amount, 0.065, 0.26);
	SPECULAR = mix(0.14, 0.22, daylight);
	METALLIC = 0.0;
}
