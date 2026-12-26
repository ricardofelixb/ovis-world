shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Hyper-realistic Mediterranean cove & Aegean ocean shader:
// - Analytical vnoise_grad() multi-octave directional swell + capillary wave normals (zero screen-door noise!).
// - Luminous turquoise/aquamarine shallow cove glow over pale limestone seabed & cove beach,
//   transitioning smoothly into rich Mediterranean emerald-cerulean and deep Aegean sapphire-cobalt ocean.
// - Organic animated lacy white surf foam hugging karst limestone cliffs, sea-stacks & vessel waterlines.
// - Crisp sun-glitter path by day, warm rose-gold sunset reflection track, and delicate broken
//   wave-perturbed silver moonlight shimmer at night (NEVER a solid oval blob!).
// - Real-time SSR cliffs/cypresses/yacht reflections (toggled live via reflections + low_detail).

uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;

uniform float hour = 12.0;
uniform float rain_amount = 0.0;
uniform float daylight = 1.0;
uniform float golden_hour = 0.0;
uniform float cabin_glow = 0.0;
uniform vec3 sun_direction = vec3(0.35, 0.58, -0.74);
uniform vec3 sun_color : source_color = vec3(1.0, 0.96, 0.88);
uniform vec3 fog_color : source_color = vec3(0.76, 0.85, 0.94);
uniform vec3 sky_tint : source_color = vec3(0.42, 0.68, 0.92);
uniform vec3 moon_direction = vec3(0.26, 0.36, -0.89);
uniform float ocean_level = -20.0;
uniform vec2 yacht_pos = vec2(11.0, -238.0);
uniform float yacht_yaw = -0.30;
uniform vec2 sailboat_pos = vec2(34.0, -268.0);
uniform float sailboat_yaw = 0.58;
uniform bool still = false;
uniform bool low_detail = false;
uniform bool reflections = true;

varying vec3 v_world_pos;
varying float v_depth;
varying float v_cliff_foam;

float hash21(vec2 p) {
	vec3 q = fract(p.xyx * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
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
		p = rot * p * 2.04 + vec2(11.3, 5.7);
		a *= 0.5;
	}
	return v;
}

vec3 wave_octave(vec2 p, vec2 dir, float freq, float speed, float t) {
	vec2 perp = vec2(-dir.y, dir.x);
	vec2 q = vec2(dot(p, dir) * freq + t * speed, dot(p, perp) * freq * 0.52);
	vec3 ng = vnoise_grad(q);
	vec2 grad_xz = (dir * (ng.y * freq) + perp * (ng.z * freq * 0.52));
	return vec3(ng.x - 0.5, grad_xz.x, grad_xz.y);
}

float vessel_foam(vec2 wp, vec2 center, float yaw, float half_len, float half_beam, float t) {
	vec2 d = wp - center;
	float cy = cos(yaw);
	float sy = sin(yaw);
	vec2 loc = vec2(d.x * cy - d.y * sy, d.x * sy + d.y * cy);
	vec2 norm = vec2(loc.x / max(half_len, 1.0), loc.y / max(half_beam, 1.0));
	float r = length(norm);
	float ring = exp(-pow(max(abs(r - 1.08) / 0.16, 1e-6), 2.0));
	float ripple = 0.55 + 0.45 * sin(r * 16.0 - t * 2.2);
	float noise_break = smoothstep(0.32, 0.72, vnoise_grad(wp * 0.65 + vec2(t * 0.18, -t * 0.12)).x);
	return ring * ripple * noise_break * smoothstep(0.68, 0.94, r);
}

vec3 ocean_reflection(vec3 origin, vec3 ray, mat4 projection, mat4 inverse_proj, vec3 fallback) {
	float view_dist = length(origin);
	float stride = max(0.28, view_dist * 0.0085);
	float dist_along = max(0.35, view_dist * 0.010);
	for (int i = 0; i < 28; i++) {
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
		if (penetration > 0.10 && hit_z < origin.z - 0.35) {
			float near_t = dist_along - stride;
			for (int j = 0; j < 5; j++) {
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
			float max_thick = min(stride * 1.15, 14.0);
			float conf = 1.0 - smoothstep(max_thick * 0.55, max_thick + 2.5, penetration);
			vec2 margin = min(uv, 1.0 - uv);
			conf *= smoothstep(0.0, 0.06, min(margin.x, margin.y));
			return mix(fallback, textureLod(screen_tex, uv, 0.0).rgb, conf);
		}
		stride *= 1.16;
	}
	return fallback;
}

void vertex() {
	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	v_depth = clamp(COLOR.r, 0.0, 1.0);
	v_cliff_foam = clamp(COLOR.g, 0.0, 1.0);

	if (!still && !low_detail) {
		float near_fade = 1.0 - smoothstep(90.0, 320.0, length(wp.xz));
		float swell = sin(wp.x * 0.075 + wp.z * 0.105 + TIME * 0.85) * 0.13
			+ cos(wp.x * 0.13 - wp.z * 0.09 + TIME * 1.12) * 0.065;
		float disp = swell * near_fade * (0.28 + 0.72 * v_depth);
		VERTEX.y += disp;
		wp.y += disp;
	}
	v_world_pos = wp.xyz;
}

void fragment() {
	float t = still ? 0.0 : TIME;
	vec2 wp = v_world_pos.xz;
	float cam_dist = length(v_world_pos - CAMERA_POSITION_WORLD);

	float fine_fade = 1.0 - smoothstep(75.0, 280.0, cam_dist);
	float mid_fade = 1.0 - smoothstep(160.0, 620.0, cam_dist);
	float macro_fade = 1.0 - smoothstep(460.0, 1320.0, cam_dist);

	// Multi-octave analytical Mediterranean swell + chop + capillary ripples (ZERO finite differences!).
	float chop_boost = 1.0 + 0.55 * rain_amount;
	vec3 w1 = wave_octave(wp, normalize(vec2(0.28, 0.96)), 0.075, 0.34, t);
	vec3 w2 = wave_octave(wp + vec2(19.3, -11.7), normalize(vec2(-0.54, 0.84)), 0.155, 0.52, t);
	vec3 w3 = (mid_fade > 0.01) ? wave_octave(wp + vec2(-7.1, 23.4), normalize(vec2(0.74, 0.67)), 0.36, 0.86, t) : vec3(0.0);
	vec3 w4 = (!low_detail && fine_fade > 0.01) ? wave_octave(wp + vec2(31.4, 8.9), normalize(vec2(-0.24, 0.97)), 0.96, 1.38, t) : vec3(0.0);
	vec3 w5 = (!low_detail && fine_fade > 0.02) ? wave_octave(wp - vec2(14.2, 17.8), normalize(vec2(0.86, -0.51)), 2.15, 1.85, t) : vec3(0.0);

	vec2 wave_grad =
		w1.yz * (0.34 * macro_fade) +
		w2.yz * (0.24 * macro_fade) +
		w3.yz * (0.16 * mid_fade) +
		w4.yz * (0.085 * fine_fade) +
		w5.yz * (0.036 * fine_fade);
	wave_grad *= chop_boost;

	vec3 world_n = normalize(vec3(-wave_grad.x, 1.0, -wave_grad.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(world_n, 0.0)).xyz);

	// --- True scene water-column depth from depth_tex (wraps 3D karst outcrops, sea-stacks & submerged boulders!) ---
	float raw_scene_depth = textureLod(depth_tex, SCREEN_UV, 0.0).r;
	float scene_col_m = v_depth * 14.0;
	bool has_underwater_geo = false;
	if (raw_scene_depth > 0.0001) {
		vec4 scene_view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw_scene_depth, 1.0);
		float scene_z = scene_view.z / max(abs(scene_view.w), 1e-5);
		float ray_thick = max(VERTEX.z - scene_z, 0.0);
		float view_down = max(abs(normalize(CAMERA_POSITION_WORLD - v_world_pos).y), 0.14);
		scene_col_m = clamp(ray_thick * view_down, 0.0, 24.0);
		has_underwater_geo = (scene_z < VERTEX.z - 0.02);
	}
	// Blend terrain vertex depth with real depth_tex water column so 3D rocks, submerged boulders & cliffs get accurate clarity & foam!
	float eff_depth_m = min(v_depth * 13.5, scene_col_m);
	float d = clamp(eff_depth_m / 11.5, 0.0, 1.0);
	float shallow_t = smoothstep(0.0, 0.38, d);
	float mid_t = smoothstep(0.18, 0.78, d);

	// Dual-layer animated sunlight caustic web dancing over shallow sandbars, pebbles & submerged boulders!
	float caust = 0.0;
	if (!low_detail && eff_depth_m < 5.6) {
		vec2 cp = wp * 0.48 + wave_grad * 2.1;
		float c1 = vnoise_grad(cp + vec2(t * 0.24, -t * 0.18)).x;
		float c2 = vnoise_grad(cp * 1.52 - vec2(t * 0.19, t * 0.26) + vec2(3.7, -5.1)).x;
		float web_a = pow(max(1.0 - abs(c1 - c2) * 2.8, 1e-6), 3.2);
		float c3 = vnoise_grad(wp * 0.92 + vec2(-t * 0.14, t * 0.21) + wave_grad * 1.5).x;
		float web_b = pow(max(1.0 - abs(c3 - 0.5) * 3.4, 1e-6), 2.8);
		float caust_fade = (1.0 - smoothstep(0.6, 5.4, eff_depth_m)) * (0.28 + 0.72 * fine_fade);
		caust = clamp(web_a * 0.85 + web_b * 0.45, 0.0, 1.35) * caust_fade;
	}

	// Serene Mediterranean water absorption: luminous crystal turquoise cove -> marine teal -> cerulean-sapphire Aegean!
	vec3 col_aqua_day = vec3(0.015, 0.32, 0.29) + vec3(0.06, 0.095, 0.075) * caust;
	vec3 col_emerald_day = vec3(0.006, 0.17, 0.21);
	vec3 col_sapphire_day = vec3(0.004, 0.061, 0.132);
	vec3 water_day = mix(col_aqua_day, col_emerald_day, shallow_t);
	water_day = mix(water_day, col_sapphire_day, mid_t);

	// Subtle backlit turquoise subsurface scatter in shallow cove wave crests!
	float crest_sss = smoothstep(0.06, 0.40, w1.x + w2.x) * (1.0 - mid_t * 0.65) * daylight;
	water_day += vec3(0.018, 0.125, 0.125) * crest_sss * 0.52;

	vec3 col_aqua_night = vec3(0.014, 0.052, 0.078);
	vec3 col_deep_night = vec3(0.008, 0.022, 0.052);
	vec3 water_night = mix(col_aqua_night, col_deep_night, smoothstep(0.05, 0.45, d));

	vec3 water_base = mix(water_night, water_day, daylight);
	vec3 transmitted = vec3(0.0);
	water_base = mix(water_base, water_base * vec3(1.10, 0.88, 0.84), golden_hour * 0.40);

	// --- Crystal-clear shallow rocky seabed refraction (< 5.2m): submerged pale sandbars, pebbles & 3D boulders! ---
	if (!low_detail && has_underwater_geo && eff_depth_m < 5.2) {
		vec2 refr_offset = wave_grad * clamp(eff_depth_m * 0.008, 0.002, 0.020) * (0.35 + 0.65 * fine_fade);
		vec2 refr_uv = clamp(SCREEN_UV + refr_offset, vec2(0.002), vec2(0.998));
		float refr_depth = textureLod(depth_tex, refr_uv, 0.0).r;
		vec2 sample_uv = SCREEN_UV;
		if (refr_depth > 0.0001) {
			vec4 rview = INV_PROJECTION_MATRIX * vec4(refr_uv * 2.0 - 1.0, refr_depth, 1.0);
			float rz = rview.z / max(abs(rview.w), 1e-5);
			// Guard against above-water objects (hull, cliff tops, terrace) leaking into underwater refraction!
			if (rz < VERTEX.z - 0.05) {
				sample_uv = refr_uv;
			}
		}
		vec3 seabed_rgb = textureLod(screen_tex, sample_uv, 0.0).rgb;
		// Add crisp sunlit caustics + pebble micro-dapple on the visible underwater floor & 3D submerged boulders
		float pebble_glint = vnoise_grad(wp * 2.8 + vec2(1.9, -3.4)).x;
		vec3 seabed_lit = seabed_rgb * (0.92 + 0.16 * pebble_glint + caust * 0.65);
		// Physically grounded Beer-Lambert depth absorption (red absorbs fast -> luminous crystal turquoise clarity!)
		// The screen sample is already lit. Apply absorption along the
		// viewing ray and add it once, outside the water lighting pass.
		float path = eff_depth_m / max(0.66, dot(NORMAL, VIEW));
		vec3 beer_trans = exp(-path * vec3(0.62, 0.20, 0.145));
		float clarity = (1.0 - smoothstep(0.0, 5.2, eff_depth_m)) * (0.35 + 0.58 * daylight);
		transmitted = seabed_lit * beer_trans * clarity;
		water_base *= 1.0 - clarity;
	}

	// Subtle dark hull shadow tint directly beneath anchored yacht & sailboat!
	vec2 yd = wp - yacht_pos;
	float cy_s = cos(yacht_yaw);
	float sy_s = sin(yacht_yaw);
	vec2 yloc_s = vec2(yd.x * cy_s - yd.y * sy_s, yd.x * sy_s + yd.y * cy_s);
	float y_shadow = exp(-dot(yloc_s / vec2(22.0, 6.2), yloc_s / vec2(22.0, 6.2))) * 0.34;
	water_base *= (1.0 - y_shadow * daylight);

	// --- Soft Cyan-Aquamarine Underwater Hull Transom & Side LED Light Pool at Dusk & Night! ---
	vec3 underwater_led_emit = vec3(0.0);
	float led_w = clamp(max(cabin_glow, 1.0 - smoothstep(0.08, 0.56, daylight)), 0.0, 1.0);
	if (led_w > 0.01) {
		// Luminous cyan-aquamarine halo radiating around yacht transom (x ~ -21) and aft-midship hull flanks (x ~ -21..+4)
		vec2 transom_d = vec2((yloc_s.x + 21.0) / 11.5, yloc_s.y / 9.5);
		float transom_pool = exp(-dot(transom_d, transom_d));
		vec2 flank_d = vec2((yloc_s.x + 6.5) / 18.0, (abs(yloc_s.y) - 4.0) / 6.2);
		float flank_pool = exp(-dot(flank_d, flank_d)) * smoothstep(-24.0, -17.0, yloc_s.x) * (1.0 - smoothstep(4.0, 13.0, yloc_s.x));
		float hull_pool = clamp(transom_pool * 1.05 + flank_pool * 0.68, 0.0, 1.15);
		if (hull_pool > 0.005) {
			float led_caust = 0.64 + 0.36 * vnoise_grad(wp * 0.95 + vec2(t * 0.25, -t * 0.20) + wave_grad * 3.0).x;
			vec3 cyan_core = vec3(0.06, 0.86, 0.98);
			vec3 aqua_outer = vec3(0.02, 0.44, 0.66);
			vec3 led_col = mix(aqua_outer, cyan_core, clamp(hull_pool * 0.85, 0.0, 1.0));
			underwater_led_emit = led_col * hull_pool * led_caust * led_w * 0.68;
		}
	}

	// --- Organic Lacy White Surf Foam driven by true depth_tex water column around ALL cliffs, boulders & vessels ---
	float foam_fbm = fbm(wp * 0.34 + vec2(t * 0.08, -t * 0.05) + wave_grad * 0.9);
	float foam_detail = vnoise_grad(wp * 1.15 - vec2(t * 0.14, t * 0.11)).x;
	float surge = 0.5 + 0.5 * sin(t * 1.15 - scene_col_m * 3.8 + foam_fbm * 5.6);
	// Thin delicate lacy contact rim right where water meets rock/sand (0.0..1.4m vertical column depth!)
	float contact_rim = (1.0 - smoothstep(0.02, 0.48, scene_col_m)) * smoothstep(0.26, 0.66, foam_fbm * 0.7 + foam_detail * 0.3);
	float surf_wash = (1.0 - smoothstep(0.15, 1.55, scene_col_m)) * (0.35 + 0.65 * surge)
		* smoothstep(0.46, 0.78, foam_fbm * 0.65 + foam_detail * 0.35);
	float lacy_foam = clamp(max(contact_rim * 0.82, surf_wash * 0.72), 0.0, 0.85);

	float y_foam = vessel_foam(wp, yacht_pos, yacht_yaw, 17.5, 3.6, t) * 0.52;
	float s_foam = vessel_foam(wp, sailboat_pos, sailboat_yaw, 8.6, 2.3, t) * 0.44;
	float foam = clamp(max(lacy_foam, max(y_foam, s_foam)), 0.0, 0.86);

	vec3 foam_col = mix(vec3(0.20, 0.30, 0.44), vec3(0.74, 0.79, 0.83), daylight);
	foam_col = mix(foam_col, foam_col * sun_color, golden_hour * 0.45);

	// --- Sky, Sunset, Broken Wave-Perturbed Moonlight & SSR Reflections ---
	vec3 refl_view = reflect(-VIEW, NORMAL);
	vec3 refl_world = normalize((INV_VIEW_MATRIX * vec4(refl_view, 0.0)).xyz);

	// Keep daytime sky reflection crisp rich cerulean-sky blue (NEVER blinding washed-out white!)
	vec3 day_sky_low = mix(sky_tint, fog_color, 0.48) * 0.48;
	vec3 day_sky_high = sky_tint * 0.42;
	vec3 night_sky_low = vec3(0.022, 0.050, 0.105);
	vec3 night_sky_high = vec3(0.010, 0.024, 0.062);
	vec3 sky_low = mix(night_sky_low, day_sky_low, daylight);
	vec3 sky_high = mix(night_sky_high, day_sky_high, daylight);
	vec3 sky_refl = mix(sky_low, sky_high, smoothstep(0.0, 0.48, max(refl_world.y, 0.0)));
	sky_refl = mix(sky_refl, sun_color * 0.52, golden_hour * (1.0 - smoothstep(0.0, 0.32, max(refl_world.y, 0.0))) * 0.72);

	// Crisp sparkling sun-glitter facets by day & warm golden sunset reflection track!
	vec3 s_dir = normalize(sun_direction);
	float sun_align = max(dot(refl_world, s_dir), 0.0);
	float glitter_break = smoothstep(0.44, 0.86, vnoise_grad(wp * 0.95 + wave_grad * 5.0 + vec2(t * 0.4, -t * 0.3)).x);
	float sun_glitter = pow(max(sun_align, 1e-6), 280.0) * (0.35 + 1.25 * glitter_break) * daylight * (1.0 - rain_amount * 0.65);
	float sunset_track = pow(max(sun_align, 1e-6), 34.0) * (0.30 + 0.70 * glitter_break) * golden_hour * 0.75;
	sky_refl += sun_color * (sun_glitter * 1.45 + sunset_track * 0.72);

	// Delicate broken wave-perturbed silver moonlight shimmer at night (NEVER a solid oval blob!).
	float night_w = 1.0 - smoothstep(0.05, 0.34, daylight);
	if (night_w > 0.01) {
		vec3 m_dir = normalize(moon_direction);
		vec3 broken_n = normalize(vec3(-wave_grad.x * 2.8, 1.0, -wave_grad.y * 5.8));
		vec3 v_world = normalize(CAMERA_POSITION_WORLD - v_world_pos);
		vec3 m_refl = reflect(-v_world, broken_n);
		float m_align = max(dot(m_refl, m_dir), 0.0);
		float wavelet_u = vnoise_grad(vec2(wp.x * 0.48 + t * 0.12, wp.y * 2.15 - t * 0.38) + wave_grad * 4.5).x;
		float wavelet_v = vnoise_grad(vec2(wp.x * 1.25 - t * 0.22, wp.y * 4.1 + t * 0.52)).x;
		float crest_mask = smoothstep(0.48, 0.84, wavelet_u * 0.62 + wavelet_v * 0.38);
		float moon_glint = pow(max(m_align, 1e-6), 72.0) * crest_mask * 0.72
			+ pow(max(m_align, 1e-6), 210.0) * smoothstep(0.56, 0.88, wavelet_v) * 1.15;
		vec3 moon_silver = vec3(0.74, 0.84, 0.98);
		sky_refl += moon_silver * moon_glint * night_w * (1.0 - rain_amount * 0.55);

		// Symmetric localized warm golden shimmer beneath the illuminated yacht cabin windows at night!
		vec2 yrel = wp - yacht_pos;
		float cy = cos(yacht_yaw);
		float sy = sin(yacht_yaw);
		vec2 yloc = vec2(yrel.x * cy - yrel.y * sy, yrel.x * sy + yrel.y * cy);
		vec2 ynorm = vec2(yloc.x / 16.5, (yloc.y - 4.5) / 14.0);
		float y_strip = exp(-dot(ynorm, ynorm));
		float y_rip = smoothstep(0.32, 0.78, wavelet_u * 0.6 + wavelet_v * 0.4);
		sky_refl += vec3(1.0, 0.66, 0.28) * y_strip * y_rip * night_w * 0.62;
	}

	vec3 reflected_col = sky_refl;
	float ssr_fade = 1.0 - smoothstep(240.0, 380.0, cam_dist);
	if (reflections && !low_detail && refl_world.y > 0.005 && foam < 0.85 && ssr_fade > 0.01) {
		vec3 ssr_hit = ocean_reflection(VERTEX, refl_view, PROJECTION_MATRIX, INV_PROJECTION_MATRIX, sky_refl);
		reflected_col = mix(sky_refl, ssr_hit, ssr_fade);
	}

	// Physically grounded Schlick Fresnel calibrated so shallow cove stays crystal-clear turquoise & far sea serene sapphire!
	float ndotv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fresnel = (0.022 + 0.66 * pow(max(1.0 - ndotv, 1e-6), 4.0)) * (1.0 - foam * 0.82);

	// Soft coastal blue horizon blend starting far out (520..1360m) so mid-bay stays rich saturated sapphire!
	float horizon_haze = smoothstep(520.0, 1360.0, cam_dist) * 0.72;
	vec3 horizon_col = mix(vec3(0.032, 0.068, 0.145), mix(sky_tint, fog_color, 0.42) * 0.64, daylight);
	horizon_col = mix(horizon_col, sun_color * 0.65, golden_hour * 0.55);
	vec3 surface_col = mix(water_base, foam_col, foam);
	// Gentle ambient underwater scatter lift so shaded cove areas stay softly luminous marine teal (no harsh navy jump!).
	vec3 cove_scatter = water_base * (0.20 * daylight * (1.0 - mid_t * 0.55) * (1.0 - foam));
	vec3 final_albedo = mix(surface_col * (1.0 - fresnel * 0.55), horizon_col, horizon_haze);
	vec3 final_emit = (reflected_col * fresnel + cove_scatter + underwater_led_emit * (1.0 - foam * 0.5)) * (1.0 - horizon_haze * 0.55);

	// Suppress raw DirectionalLight PBR moon specular blob at night so ONLY our analytical
	// broken wave-perturbed silver moonlight ripples shimmer across the dark sea!
	float night_spec_damp = smoothstep(0.05, 0.38, daylight);
	RADIANCE = vec4(0.0, 0.0, 0.0, 1.0 - foam * 0.78);
	EMISSION = max(final_emit + transmitted * (1.0 - fresnel) * (1.0 - foam), vec3(0.0));
	ALBEDO = max(final_albedo, vec3(0.0));
	ROUGHNESS = clamp(mix(mix(0.26, 0.075, night_spec_damp) + 0.08 * rain_amount, 0.68, foam), 0.06, 0.85);
	SPECULAR = mix(0.04, 0.58, night_spec_damp) * (1.0 - foam * 0.70);
	METALLIC = 0.0;
}
