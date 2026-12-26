shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

// Stratified Mediterranean karst limestone cliff, mountain perch & offshore island shader:
// - surface_mode 0: Near/mid coastal karst cliff terrain (warm honey-travertine & pale buff-grey
//   limestone walls, rich Mediterranean olive-pine maquis slopes, pale pebble cove beach, wet splash zone).
// - surface_mode 1: Distant offshore Mediterranean mountain islands (Z = -420..-1200) in soft
//   warm-blue coastal atmospheric haze (NEVER blown-out snow white!).
// - surface_mode 2: Placed 3D kit karst cliff outcrops, sea-stacks & boulders with organic
//   triplanar sedimentary rock grain, vertical fissures & live bind_pbr_textures("cliff_limestone").

uniform sampler2D rock_albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D rock_normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D rock_ao_tex : filter_linear_mipmap, repeat_enable;
uniform bool use_rock_textures = false;
uniform bool use_rock_ao = false;
uniform float rock_uv_scale = 0.20;

uniform int surface_mode = 0;
uniform float ocean_level = -20.0;
uniform float rain_amount = 0.0;
uniform float daylight = 1.0;
uniform float golden_hour = 0.0;
uniform vec3 sun_color : source_color = vec3(1.0, 0.96, 0.88);
uniform vec3 fog_color : source_color = vec3(0.76, 0.85, 0.94);
uniform vec3 sky_tint : source_color = vec3(0.42, 0.68, 0.92);
uniform bool low_detail = false;

varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec4 v_vcol;

float hash21(vec2 p) {
	vec3 q = fract(p.xyx * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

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
		p = rot * p * 2.05 + vec2(7.3, 11.9);
		a *= 0.5;
	}
	return v;
}

float ridged_fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	for (int i = 0; i < 3; i++) {
		float n = 1.0 - abs(vnoise_grad(p).x * 2.0 - 1.0);
		v += a * (n * n);
		p = rot * p * 2.12 + vec2(5.1, 13.7);
		a *= 0.5;
	}
	return v;
}

vec4 project_triplanar(sampler2D tex, vec3 p, vec3 weight) {
	return texture(tex, p.zy) * weight.x + texture(tex, p.xz) * weight.y + texture(tex, p.xy) * weight.z;
}

vec3 triplanar_normal(sampler2D ntex, vec3 p, vec3 weight, vec3 n, float strength) {
	vec2 nx = texture(ntex, p.zy).rg * 2.0 - 1.0;
	vec2 ny = texture(ntex, p.xz).rg * 2.0 - 1.0;
	vec2 nz = texture(ntex, p.xy).rg * 2.0 - 1.0;
	vec3 slope = vec3(0.0, -nx.y, nx.x) * weight.x
		+ vec3(ny.x, 0.0, -ny.y) * weight.y
		+ vec3(nz.x, -nz.y, 0.0) * weight.z;
	return normalize(n + strength * (slope - dot(n, slope) * n));
}

float tri_vnoise(vec3 p, vec3 tw) {
	return vnoise_grad(p.zy).x * tw.x + vnoise_grad(p.xz).x * tw.y + vnoise_grad(p.xy).x * tw.z;
}

float tri_fbm(vec3 p, vec3 tw) {
	return fbm(p.zy) * tw.x + fbm(p.xz) * tw.y + fbm(p.xy) * tw.z;
}

vec3 fbm_grad(vec2 p) {
	// Multi-octave rotated value-noise gradient: rotating each octave by ~37 deg and rotating
	// its analytical gradient back into world space eliminates axis-aligned lattice grid lines!
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	mat2 cur_rot = mat2(vec2(1.0, 0.0), vec2(0.0, 1.0));
	float val = 0.0;
	vec2 grad = vec2(0.0);
	float amp = 0.5;
	float freq = 1.0;
	for (int i = 0; i < 3; i++) {
		vec3 ng = vnoise_grad(cur_rot * p * freq + vec2(float(i) * 7.3, float(i) * -11.9));
		val += amp * ng.x;
		// Chain rule: grad_p = (cur_rot^T * ng.yz) * freq
		vec2 g_world = transpose(cur_rot) * ng.yz;
		grad += amp * g_world * freq;
		cur_rot = rot * cur_rot;
		freq *= 2.03;
		amp *= 0.5;
	}
	return vec3(val, grad.x, grad.y);
}

vec3 tri_grad_pert(vec3 p, vec3 tw, vec3 wn, float strength) {
	vec3 gx = fbm_grad(p.zy);
	vec3 gy = fbm_grad(p.xz);
	vec3 gz = fbm_grad(p.xy);
	vec3 pert = vec3(0.0, -gx.z, -gx.y) * tw.x
		+ vec3(-gy.y, 0.0, -gy.z) * tw.y
		+ vec3(-gz.y, -gz.z, 0.0) * tw.z;
	pert -= dot(wn, pert) * wn;
	return pert * strength;
}

void vertex() {
	v_vcol = COLOR;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	vec3 wn = normalize(v_world_normal);
	vec3 tw = wn * wn;
	tw *= tw;
	tw /= max(dot(tw, vec3(1.0)), 0.0001);

	float cam_dist = length(v_world_pos - CAMERA_POSITION_WORLD);

	// Organic domain-warped karst limestone strata & vertical cleavage (ZERO repeating diagonal rock stripes!).
	// Blend radial & curved domain-warped lateral coords so sheer cliffs never show fixed-angle banding!
	vec2 xz_w = v_world_pos.xz + vec2(fbm(v_world_pos.xz * 0.036 + vec2(3.1, -2.4)), fbm(v_world_pos.xz * 0.036 + vec2(-4.7, 5.2))) * 9.5;
	float side_coord = fbm(xz_w * 0.045) * 28.0 + length(xz_w * 0.16);
	vec2 p_side = vec2(side_coord, v_world_pos.y);
	float warp_a = fbm(vec2(xz_w.x * 0.055, xz_w.y * 0.055) + vec2(2.1, -3.7)) * 6.5;
	float warp_b = fbm(vec2(v_world_pos.x * 0.12 - v_world_pos.z * 0.09, v_world_pos.y * 0.09)) * 2.8;
	vec3 strata_g = vnoise_grad(vec2(p_side.x * 0.14 + warp_b * 0.42, (p_side.y + warp_a) * 0.42));
	vec3 cleave_g = low_detail ? vec3(0.5, 0.0, 0.0) : vnoise_grad(vec2(xz_w.x * 0.32 + xz_w.y * 0.26, v_world_pos.y * 0.14));
	float fine_v = low_detail ? 0.5 : tri_vnoise(v_world_pos * 1.45 + vec3(warp_b * 0.6, warp_a * 0.35, -warp_b * 0.5), tw);
	float grain_v = low_detail ? 0.5 : tri_vnoise(v_world_pos * 4.2 + vec3(1.7, -2.3, 3.1), tw);
	float crag = low_detail ? 0.5 : ridged_fbm(vec2(xz_w.x * 0.16 + warp_b * 0.30, v_world_pos.y * 0.16 + xz_w.y * 0.12));
	float v_cleave = low_detail ? 0.5 : ridged_fbm(vec2(xz_w.x * 0.28 - xz_w.y * 0.24, v_world_pos.y * 0.085));

	// Physically grounded linear-space Mediterranean karst limestone palette (warm honey-travertine,
	// weathered buff-limestone, warm sienna streaks, deep fissure crevices — NEVER blown-out white!).
	vec3 lime_crevice = vec3(0.052, 0.048, 0.046);
	vec3 lime_grey = vec3(0.165, 0.155, 0.140);
	vec3 lime_buff = vec3(0.295, 0.255, 0.202);
	vec3 lime_ochre = vec3(0.285, 0.182, 0.105);

	float tone = clamp(strata_g.x * 0.42 + crag * 0.34 + fine_v * 0.16 + grain_v * 0.08, 0.0, 1.0);
	vec3 rock = mix(lime_grey, lime_buff, smoothstep(0.24, 0.78, tone));
	float crevice_mask = smoothstep(0.18, 0.58, v_cleave * 0.56 + crag * 0.44);
	rock = mix(lime_crevice, rock, 0.28 + 0.72 * crevice_mask);

	// Warm iron-rich ochre/terracotta mineral veining along weathered karst cliff faces!
	float ochre_n = fbm(vec2(p_side.x * 0.075 - 1.9, p_side.y * 0.14 + 3.4));
	rock = mix(rock, lime_ochre, smoothstep(0.46, 0.78, ochre_n) * 0.54);

	float rock_rough = 0.90 - 0.12 * fine_v;
	float ao = (0.48 + 0.52 * crevice_mask) * clamp(v_vcol.r, 0.46, 1.0);
	vec3 world_n = wn;

	if (use_rock_textures && surface_mode != 1) {
		if (surface_mode == 0) {
			if (low_detail) {
				vec3 uvw_low = v_world_pos * 0.11;
				vec4 rtex = project_triplanar(rock_albedo_tex, uvw_low, tw);
				rock = mix(rock, rtex.rgb * 0.68, 0.36);
				rock_rough = mix(rock_rough, clamp(rtex.a, 0.54, 0.96), 0.58);
				if (use_rock_ao) {
					ao *= mix(1.0, project_triplanar(rock_ao_tex, uvw_low, tw).r, 0.60);
				}
			} else {
				// True 3D orthonormal cross-rotation (~75 deg across ALL triplanar planes, including Y!)
				// plus lightweight tri_vnoise domain warp breaks up directional rock striations on sunlit hillsides.
				vec3 domain_warp = (vec3(
					tri_vnoise(v_world_pos * 0.11 + vec3(1.7, -3.2, 2.5), tw),
					tri_vnoise(v_world_pos * 0.11 + vec3(-2.4, 4.1, -1.3), tw),
					tri_vnoise(v_world_pos * 0.11 + vec3(3.9, 1.5, 4.8), tw)
				) - 0.5) * 4.2;
				vec3 wp_warp = v_world_pos + domain_warp;
				vec3 uvw_a = wp_warp * 0.11;
				// 3D rotation mixing X, Y, and Z so X/Y/Z triplanar faces are ALL cross-rotated ~75-85 deg!
				mat3 rot3 = mat3(
					vec3(0.2588, 0.8365, -0.4830),
					vec3(-0.4830, 0.5000, 0.7198),
					vec3(0.8365, 0.2241, 0.5000)
				);
				vec3 uvw_b = (rot3 * wp_warp) * 0.19 + vec3(0.37, 0.19, -0.29);
				float blend = smoothstep(0.24, 0.76, tri_vnoise(v_world_pos * 0.065 + vec3(3.1, 1.4, -5.4), tw));
				float w_b = mix(0.34, 0.66, blend);
				vec4 rtex = mix(project_triplanar(rock_albedo_tex, uvw_a, tw), project_triplanar(rock_albedo_tex, uvw_b, tw), w_b);
				rock = mix(rock, rtex.rgb * 0.68, 0.36);
				rock_rough = mix(rock_rough, clamp(rtex.a, 0.54, 0.96), 0.58);
				if (use_rock_ao) {
					float ao_a = project_triplanar(rock_ao_tex, uvw_a, tw).r;
					float ao_b = project_triplanar(rock_ao_tex, uvw_b, tw).r;
					ao *= mix(1.0, mix(ao_a, ao_b, w_b), 0.60);
				}
				vec3 na = triplanar_normal(rock_normal_tex, uvw_a, tw, wn, 0.26);
				vec3 nb = triplanar_normal(rock_normal_tex, uvw_b, tw, wn, 0.24);
				world_n = normalize(mix(na, nb, w_b));
			}
		} else {
			vec3 uvw = v_world_pos * rock_uv_scale;
			vec4 rtex = project_triplanar(rock_albedo_tex, uvw, tw);
			rock = mix(rock, rtex.rgb * 0.68, 0.72);
			rock_rough = mix(rock_rough, clamp(rtex.a, 0.48, 0.96), 0.76);
			if (use_rock_ao) {
				ao *= project_triplanar(rock_ao_tex, uvw, tw).r;
			}
			if (!low_detail) {
				world_n = triplanar_normal(rock_normal_tex, uvw, tw, wn, 0.92);
			}
		}
	} else if (!low_detail && surface_mode != 1) {
		// Tangent-plane-projected karst rock normal perturbation (clamped <= 0.42 so dot(world_n, wn) > 0.92 everywhere!).
		vec3 pert = vec3(
			-(strata_g.y * 0.42 + cleave_g.y * 0.44),
			-(strata_g.z * 0.46),
			-(strata_g.y * 0.36 + cleave_g.y * 0.38)
		) + tri_grad_pert(v_world_pos * 1.65, tw, wn, 0.24);
		pert -= dot(wn, pert) * wn;
		float plen = length(pert);
		if (plen > 0.42) {
			pert *= (0.42 / plen);
		}
		world_n = normalize(wn + pert);
	}

	vec3 col = rock;
	float rough = rock_rough;

	if (surface_mode == 0) {
		// Rich isotropic triplanar Mediterranean garrigue: wild thyme, rosemary, dry summer grass & pale limestone scree!
		// Using true triplanar 3D sampling prevents ANY vertical/diagonal stretching on steep hillsides!
		vec3 wp = v_world_pos;
		float scrub_macro = tri_fbm(wp * 0.075 + vec3(4.2, 1.3, -1.9), tw);
		float tuft_mid = tri_fbm(wp * 0.28 + vec3(-2.7, 3.1, 6.4), tw);
		float herb_v = low_detail ? 0.5 : tri_vnoise(wp * 1.25 + vec3(tuft_mid * 1.4, -scrub_macro * 1.1, tuft_mid * 0.9), tw);
		float gravel_v = low_detail ? 0.5 : tri_vnoise(wp * 3.8 + vec3(-3.2, 1.8, 7.1), tw);
		float fine_scree_v = low_detail ? 0.5 : tri_vnoise(wp * 9.5 + vec3(2.4, -4.1, -5.8), tw);

		float above_sea = smoothstep(ocean_level + 2.5, ocean_level + 9.5, wp.y);
		// Rich natural Mediterranean maquis cover on slopes & plateaus (deep rosemary/thyme/grass/gravel mottling!)
		float slope_cover = smoothstep(0.16, 0.48, wn.y + (scrub_macro - 0.44) * 0.36) * above_sea;

		vec3 rosemary_deep = vec3(0.022, 0.052, 0.022);
		vec3 thyme_sage = vec3(0.068, 0.098, 0.046);
		vec3 dry_grass = vec3(0.168, 0.136, 0.074);
		vec3 terra_soil = vec3(0.165, 0.118, 0.078);
		vec3 scree_gravel = vec3(0.245, 0.214, 0.168);

		// Organic patchy mosaic: dark rosemary cushions, silvery thyme/olive scrub, warm dry grass & limestone gravel!
		vec3 veg_col = mix(rosemary_deep, thyme_sage, smoothstep(0.26, 0.76, tuft_mid * 0.62 + herb_v * 0.38));
		float grass_patch = smoothstep(0.48, 0.82, tri_fbm(wp * 0.13 + vec3(-8.3, 2.2, 2.6), tw));
		veg_col = mix(veg_col, dry_grass, grass_patch * (0.38 + 0.32 * herb_v));
		float gravel_patch = smoothstep(0.56, 0.86, tri_fbm(wp * 0.20 + vec3(6.1, -1.7, -4.4), tw) * 0.65 + gravel_v * 0.35);
		veg_col = mix(veg_col, mix(terra_soil, scree_gravel, smoothstep(0.32, 0.78, fine_scree_v)), gravel_patch * 0.60);
		// Crisp high-frequency micro-contrast so ground reads rich & tactile even between 3D shrubs!
		veg_col *= (0.74 + 0.38 * herb_v) * (0.85 + 0.30 * fine_scree_v);

		col = mix(col, veg_col, slope_cover * 0.94);
		rough = mix(rough, 0.95 - 0.05 * gravel_patch, slope_cover * 0.86);

		// Crisp organic rotated-octave triplanar garrigue & gravel micro-normal perturbation (distance-gated, ZERO lattice lines!).
		if (!low_detail && slope_cover > 0.02 && cam_dist < 160.0) {
			float mid_fade = 1.0 - smoothstep(100.0, 160.0, cam_dist);
			vec3 veg_pert = tri_grad_pert(wp * 0.85, tw, wn, 0.16 * mid_fade);
			if (cam_dist < 75.0) {
				float near_fade = 1.0 - smoothstep(45.0, 75.0, cam_dist);
				veg_pert += tri_grad_pert(wp * 3.1 + vec3(3.1, -2.4, 5.7), tw, wn, 0.08 * near_fade);
			}
			float vlen = length(veg_pert);
			if (vlen > 0.28) {
				veg_pert *= (0.28 / vlen);
			}
			vec3 veg_n = normalize(wn + veg_pert);
			world_n = normalize(mix(world_n, veg_n, slope_cover * 0.92 * mid_fade));
		}

		// Sun-washed pale limestone sandbar, rounded pebbles & dark seagrass pockets on shallow cove seabed & beach!
		vec2 xz = wp.xz;
		float seabed_mask = (1.0 - smoothstep(ocean_level - 0.8, ocean_level + 2.2, wp.y)) * smoothstep(0.24, 0.72, wn.y);
		if (seabed_mask > 0.005) {
			float sand_bar = fbm(xz * 0.08 + vec2(2.3, -4.1));
			float pebble_n = low_detail ? 0.5 : vnoise_grad(xz * 2.8 + vec2(1.7, -2.9)).x;
			float cobble_n = low_detail ? 0.5 : vnoise_grad(xz * 7.5 - vec2(4.2, 1.3)).x;
			float ripple_n = low_detail ? 0.5 : 0.5 + 0.5 * sin(xz.x * 1.8 + xz.y * 1.2 + sand_bar * 5.2);
			vec3 sand_pale = vec3(0.76, 0.71, 0.58);
			vec3 pebble_warm = vec3(0.46, 0.41, 0.33);
			vec3 posidonia_reef = vec3(0.12, 0.24, 0.15);
			vec3 bed_col = mix(pebble_warm, sand_pale, smoothstep(0.24, 0.72, sand_bar * 0.55 + pebble_n * 0.30 + cobble_n * 0.15));
			bed_col *= (0.90 + 0.18 * ripple_n);
			float reef_patch = smoothstep(0.64, 0.88, fbm(xz * 0.14 - vec2(5.1, 3.8))) * smoothstep(ocean_level - 1.2, ocean_level - 4.2, wp.y);
			bed_col = mix(bed_col, posidonia_reef, reef_patch * 0.55);
			col = mix(col, bed_col, seabed_mask * 0.94);
			world_n = normalize(mix(world_n, wn, seabed_mask * 0.72));
		}

		ao = mix(ao, clamp(0.68 + 0.32 * (tuft_mid * 0.55 + herb_v * 0.45), 0.46, 1.0), slope_cover * 0.80);
	}

	// Wet wave-splash darkening along above-water rock splash rim (OCEAN_LEVEL..OCEAN_LEVEL+2.2m) & rain wetness!
	// Keep submerged cove seabed bright (not splash-darkened!) so crystal-clear turquoise refraction pops!
	float above_water_splash = smoothstep(ocean_level - 0.45, ocean_level + 0.25, v_world_pos.y)
		* (1.0 - smoothstep(ocean_level + 0.15, ocean_level + 2.35, v_world_pos.y + (strata_g.x - 0.5) * 0.6));
	float wetness = clamp(max(above_water_splash * 0.85, rain_amount * 0.55), 0.0, 0.90);
	col *= mix(1.0, 0.46, wetness);
	rough = mix(rough, 0.26, wetness);

	// Warm sunset golden-hour kiss on sun-facing limestone facets!
	col = mix(col, col * mix(vec3(1.0), sun_color * 1.15, 0.65), golden_hour * 0.45);

	// Atmospheric perspective: gentle on near headlands, soft hazy blue-slate Mediterranean mountains on distant islands!
	float spec_val = mix(0.28, 0.56, wetness);
	if (surface_mode == 1) {
		vec3 island_day = mix(vec3(0.085, 0.135, 0.210), vec3(0.145, 0.205, 0.285), smoothstep(0.25, 0.80, strata_g.x));
		vec3 island_night = vec3(0.014, 0.028, 0.056);
		col = mix(island_night, island_day, daylight);
		float d_haze = clamp(smoothstep(320.0, 1080.0, cam_dist) * 0.52 + 0.16, 0.0, 0.68);
		vec3 d_haze_col = mix(vec3(0.025, 0.052, 0.115), vec3(0.16, 0.26, 0.38), daylight);
		d_haze_col = mix(d_haze_col, sun_color * 0.34, golden_hour * 0.60);
		col = mix(col, d_haze_col, d_haze);
		rough = 0.98;
		spec_val = 0.04;
	} else {
		float haze = smoothstep(145.0, 480.0, cam_dist) * (0.28 + 0.18 * rain_amount);
		vec3 haze_col = mix(vec3(0.030, 0.060, 0.128), mix(fog_color, sky_tint, 0.50) * 0.55, daylight);
		col = mix(col, haze_col, haze);
	}

	NORMAL = normalize((VIEW_MATRIX * vec4(world_n, 0.0)).xyz);
	ALBEDO = max(col, vec3(0.0));
	AO = clamp(ao, 0.24, 1.0);
	ROUGHNESS = clamp(rough, 0.24, 0.98);
	SPECULAR = spec_val;
	METALLIC = 0.0;
}
