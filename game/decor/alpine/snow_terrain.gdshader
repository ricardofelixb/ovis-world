shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

// Unified triplanar alpine snow & exposed granite shader:
// surface_mode 0 = Valley snow terrain + lakebed
// surface_mode 1 = Soaring 3D sculpted snow-capped alpine mountain massif ring
// surface_mode 2 = Thick sculpted curved snow pillows crowning spruce boughs & rocks

uniform sampler2D snow_albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D snow_normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D snow_ao_tex : filter_linear_mipmap, repeat_enable;
uniform bool use_snow_textures = false;
uniform bool use_snow_ao = false;
uniform float snow_uv_scale = 0.45;

uniform sampler2D rock_albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D rock_normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D rock_ao_tex : filter_linear_mipmap, repeat_enable;
uniform bool use_rock_textures = false;
uniform bool use_rock_ao = false;
uniform float rock_uv_scale = 0.30;

uniform int surface_mode = 0;
uniform float lake_level = -2.2;
uniform float snow_amount = 0.25;
uniform float daylight = 1.0;
uniform float alpenglow = 0.0;
uniform vec3 sun_direction = vec3(0.32, 0.45, -0.78);
uniform vec3 sun_color : source_color = vec3(1.0, 0.96, 0.90);
uniform vec3 fog_color : source_color = vec3(0.74, 0.82, 0.92);
uniform vec3 sky_tint : source_color = vec3(0.56, 0.72, 0.92);
uniform float sway_strength = 0.0;
uniform bool still = false;
uniform bool low_detail = false;

varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec4 v_vcol;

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

float ridged_fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	for (int i = 0; i < 4; i++) {
		float n = 1.0 - abs(vnoise_grad(p).x * 2.0 - 1.0);
		v += a * (n * n);
		p = rot * p * 2.12 + vec2(7.1, 13.7);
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

void vertex() {
	v_vcol = COLOR;
	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	if (surface_mode == 2 && !still && sway_strength > 0.001) {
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
	v_world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	vec3 wn = normalize(v_world_normal);
	vec3 tw = wn * wn;
	tw *= tw;
	tw /= max(dot(tw, vec3(1.0)), 0.0001);

	float dist = length(v_world_pos.xz);
	float slope = clamp(wn.y, 0.0, 1.0);

	// Analytical snow-drift sastrugi ripples (ZERO finite differences!).
	vec3 drift_a = vnoise_grad(v_world_pos.xz * vec2(0.18, 0.44) + vec2(3.1, 7.4));
	vec3 drift_b = low_detail ? vec3(0.5, 0.0, 0.0) : vnoise_grad(v_world_pos.xz * vec2(0.75, 1.35) - vec2(5.2, 2.3));
	float drift_h = drift_a.x * 0.65 + drift_b.x * 0.35;
	vec2 snow_grad = drift_a.yz * vec2(0.18, 0.44) * 0.35 + drift_b.yz * vec2(0.75, 1.35) * 0.14;

	// Physically calibrated Nordic snow albedo (bloom-free under 4.05 noon sun; deep glacier-blue shadows!).
	vec3 snow_shadow_tint = mix(vec3(0.34, 0.46, 0.66), vec3(0.54, 0.66, 0.82), daylight);
	vec3 snow_crest_tint = mix(vec3(0.66, 0.76, 0.90), vec3(0.79, 0.83, 0.89), daylight);
	vec3 snow_col = mix(snow_shadow_tint, snow_crest_tint, smoothstep(0.20, 0.84, drift_h));
	float snow_rough = mix(0.76, 0.58, drift_h);
	float snow_ao = 1.0;

	if (use_snow_textures) {
		vec3 suvw = v_world_pos * snow_uv_scale;
		vec4 stex = project_triplanar(snow_albedo_tex, suvw, tw);
		snow_col = mix(snow_col, stex.rgb * mix(vec3(0.70, 0.78, 0.90), vec3(0.82, 0.86, 0.91), daylight), 0.74);
		snow_rough = mix(snow_rough, clamp(stex.a, 0.42, 0.92), 0.75);
		if (use_snow_ao) {
			snow_ao = project_triplanar(snow_ao_tex, suvw, tw).r;
		}
	}

	// Subtle crystalline ice sparkle glints on sunlit fresh snow!
	float sparkle = 0.0;
	if (!low_detail && daylight > 0.15) {
		vec2 cell = floor(v_world_pos.xz * 24.0 + v_world_pos.y * 12.0);
		float h_sp = hash21(cell);
		vec3 vdir = normalize(CAMERA_POSITION_WORLD - v_world_pos);
		vec3 hvec = normalize(normalize(sun_direction) + vdir);
		float spec_gate = pow(max(dot(wn, hvec), 0.0), 20.0);
		sparkle = smoothstep(0.968, 0.998, h_sp) * spec_gate * daylight * (0.50 + 0.50 * snow_amount);
	}

	// Crisp dark slate-charcoal exposed alpine granite rock with geological strata & fracture ribs!
	vec3 strata_g = vnoise_grad(vec2(v_world_pos.x * 0.055 + v_world_pos.z * 0.045, v_world_pos.y * 0.19));
	float crag_r = ridged_fbm(vec2(v_world_pos.x * 0.045 + v_world_pos.z * 0.035, v_world_pos.y * 0.065));
	float detail_r = low_detail ? 0.5 : fbm(v_world_pos.xz * 0.28 + vec2(v_world_pos.y * 0.34, 2.7));
	vec3 granite_dark = vec3(0.065, 0.078, 0.102);
	vec3 granite_mid = vec3(0.18, 0.20, 0.235);
	vec3 granite_ledge = vec3(0.32, 0.35, 0.39);
	vec3 rock_col = mix(granite_dark, granite_mid, clamp(strata_g.x * 0.45 + crag_r * 0.55, 0.0, 1.0));
	rock_col = mix(rock_col, granite_ledge, smoothstep(0.62, 0.90, detail_r) * 0.35);
	float rock_rough = mix(0.90, 0.72, crag_r);
	float rock_ao = 0.58 + 0.42 * crag_r;

	if (use_rock_textures) {
		vec3 ruvw = v_world_pos * rock_uv_scale;
		vec4 rtex = project_triplanar(rock_albedo_tex, ruvw, tw);
		rock_col = mix(rock_col, rtex.rgb * 0.82, 0.78);
		rock_rough = mix(rock_rough, clamp(rtex.a, 0.45, 0.96), 0.75);
		if (use_rock_ao) {
			rock_ao *= project_triplanar(rock_ao_tex, ruvw, tw).r;
		}
	}

	vec3 final_col = snow_col;
	float final_rough = snow_rough;
	float final_ao = snow_ao;
	float final_spec = 0.42;
	vec3 final_emission = vec3(0.0);
	vec3 final_sss = vec3(0.0);
	vec3 world_n = wn;

	if (surface_mode == 2) {
		// Delicate sculpted snow ledge perched along upper sunlit conifer boughs & rock caps.
		float pillow_ao = clamp(v_vcol.r, 0.42, 1.0);
		float up_slope = smoothstep(0.15, 0.72, wn.y);
		vec3 ledge_shadow = mix(vec3(0.38, 0.50, 0.70), vec3(0.56, 0.68, 0.84), daylight);
		vec3 ledge_top = mix(vec3(0.68, 0.78, 0.92), vec3(0.80, 0.85, 0.91), daylight);
		vec3 ledge_col = mix(ledge_shadow, ledge_top, clamp(up_slope * 0.72 + pillow_ao * 0.28, 0.0, 1.0));
		ledge_col = mix(ledge_col, snow_col, 0.42);
		// Keep distant tree snow ledges naturally integrated with far treeline (never glowing chalk).
		float tree_haze = smoothstep(95.0, 245.0, dist) * (0.24 + 0.16 * snow_amount);
		vec3 tree_haze_col = mix(vec3(0.035, 0.062, 0.125), mix(fog_color, vec3(0.56, 0.68, 0.86), 0.42), daylight);
		final_col = mix(ledge_col, tree_haze_col, tree_haze);
		vec3 sss_tint = mix(vec3(0.10, 0.18, 0.30), mix(vec3(0.34, 0.48, 0.66), sun_color * 0.66, alpenglow), daylight);
		final_sss = sss_tint * (0.16 + 0.20 * pillow_ao) * up_slope;
		final_rough = clamp(mix(0.86, 0.70, up_slope) - sparkle * 0.24, 0.28, 0.92);
		final_spec = 0.28 + sparkle * 0.28;
		final_ao = clamp(snow_ao * pillow_ao, 0.36, 1.0);
		if (use_snow_textures && !low_detail) {
			world_n = triplanar_normal(snow_normal_tex, v_world_pos * snow_uv_scale, tw, wn, 0.48);
		} else if (!low_detail) {
			world_n = normalize(wn + vec3(-snow_grad.x, 0.0, -snow_grad.y) * 0.32);
		}
		final_emission = vec3(0.82, 0.90, 1.0) * sparkle * 0.30;
	} else if (surface_mode == 1) {
		// Hyper-realistic Dolomite/Nordic sculpted alpine mountain massif!
		// 4-octave analytical normal relief + diagonal granite couloir chiseling for razor-sharp facets.
		vec3 macro_g = vnoise_grad(vec2(v_world_pos.x * 0.028 + v_world_pos.y * 0.024, v_world_pos.z * 0.028 - v_world_pos.y * 0.020));
		vec3 mid_g = vnoise_grad(vec2(v_world_pos.x * 0.088 - v_world_pos.y * 0.068, v_world_pos.z * 0.088 + v_world_pos.y * 0.056));
		vec3 fine_g = low_detail ? vec3(0.5, 0.0, 0.0) : vnoise_grad(vec2(v_world_pos.x * 0.24 + v_world_pos.z * 0.19, v_world_pos.y * 0.32));
		vec3 micro_g = low_detail ? vec3(0.5, 0.0, 0.0) : vnoise_grad(vec2(v_world_pos.x * 0.56 - v_world_pos.z * 0.44, v_world_pos.y * 0.72));
		vec3 crag_pert = vec3(
			macro_g.y * 0.42 + mid_g.y * 0.50 + fine_g.y * 0.38 + micro_g.y * 0.22,
			(mid_g.y - mid_g.z) * 0.22 + (fine_g.y - fine_g.z) * 0.14,
			macro_g.z * 0.42 + mid_g.z * 0.50 + fine_g.z * 0.38 + micro_g.z * 0.22
		);
		world_n = normalize(wn + crag_pert);
		float faceted_slope = clamp(world_n.y, 0.0, 1.0);

		// Multi-octave diagonal couloirs, steep granite ribs & horizontal strata ledges!
		float couloir_macro = ridged_fbm(vec2(v_world_pos.x * 0.026 + v_world_pos.y * 0.024, v_world_pos.z * 0.026));
		float couloir_mid = ridged_fbm(vec2(v_world_pos.x * 0.078 - v_world_pos.y * 0.062, v_world_pos.z * 0.078 + 4.3));
		float couloir_fine = low_detail ? 0.5 : ridged_fbm(vec2(v_world_pos.x * 0.21 + v_world_pos.y * 0.17, v_world_pos.z * 0.21 - 2.7));
		float couloir = couloir_macro * 0.44 + couloir_mid * 0.36 + couloir_fine * 0.20;
		float strata_band = vnoise_grad(vec2(v_world_pos.x * 0.045 + v_world_pos.z * 0.045, v_world_pos.y * 0.34)).x;
		float strata_fine = low_detail ? 0.5 : vnoise_grad(vec2(v_world_pos.x * 0.12 + v_world_pos.z * 0.12, v_world_pos.y * 0.85)).x;

		// Crisp high-frequency rock-vs-snow carving: steep cliff faces & sharp arête ridges expose dark Dolomite granite,
		// while snow packs into diagonal couloir chutes, ledges, cirques & summit crests!
		float alt_t = smoothstep(10.0, 56.0, v_world_pos.y);
		float snow_thresh = 0.66 - 0.14 * alt_t - 0.04 * snow_amount;
		float snow_signal = faceted_slope + (couloir - 0.48) * 0.46 + (strata_band - 0.50) * 0.20 + (strata_fine - 0.50) * 0.10;
		float snow_mask = smoothstep(snow_thresh - 0.035, snow_thresh + 0.035, snow_signal);
		// Carve crisp dark granite crag veins & vertical cliff chimneys on steep faces.
		float steep_cliff = 1.0 - smoothstep(0.34, 0.62, faceted_slope);
		float rock_rib = smoothstep(0.38, 0.72, couloir_mid * 0.6 + couloir_fine * 0.4);
		snow_mask *= (1.0 - steep_cliff * rock_rib * 0.90);

		// Dramatic sunlit snow facets vs deep glacial-blue shadow planes (with subtle cross-ridge shading so noon stays sculpted!).
		vec3 sdir = normalize(sun_direction);
		// Bias slightly westward for crisp alpine raking relief even near solar noon.
		vec3 raking_sun = normalize(mix(sdir, normalize(vec3(0.68, 0.42, 0.60)), 0.38 * daylight));
		float sun_facing = dot(world_n, raking_sun);
		float sun_lit = smoothstep(-0.22, 0.44, sun_facing);

		// Bloom-free physically calibrated sunlit snow vs rich glacial steel-blue shadow planes!
		vec3 mtn_snow_lit = mix(vec3(0.68, 0.78, 0.92), vec3(0.76, 0.81, 0.88), daylight);
		vec3 mtn_snow_shd = mix(vec3(0.08, 0.14, 0.26), vec3(0.30, 0.44, 0.64), daylight);
		vec3 mtn_snow = mix(mtn_snow_shd, mtn_snow_lit, sun_lit);
		// Subtle wind-packed snow contour variation across snowfields.
		mtn_snow *= 0.90 + 0.16 * strata_fine;

		// Craggy charcoal-slate Dolomite granite rock with stratified mineral ledges!
		vec3 mtn_rock_shd = mix(vec3(0.025, 0.036, 0.062), vec3(0.075, 0.095, 0.135), daylight);
		vec3 mtn_rock_lit = mix(vec3(0.075, 0.095, 0.135), vec3(0.20, 0.23, 0.28), daylight);
		vec3 mtn_rock = mix(mtn_rock_shd, mtn_rock_lit, clamp(sun_lit * 0.62 + couloir_fine * 0.38, 0.0, 1.0));
		mtn_rock *= 0.80 + 0.34 * strata_band;
		mtn_rock = mix(mtn_rock, rock_col * mix(0.60, 0.96, sun_lit), 0.36);

		// Sub-alpine dark evergreen foothill apron (Y < 14m) grounding the mountain base behind the far treeline.
		float foothill = 1.0 - smoothstep(1.5, 14.0, v_world_pos.y + (couloir - 0.5) * 6.0);
		vec3 pine_apron = mix(vec3(0.032, 0.068, 0.058), mtn_snow_shd * 0.82, snow_mask * 0.48);
		vec3 mtn_col = mix(mtn_rock, mtn_snow, snow_mask);
		mtn_col = mix(mtn_col, pine_apron, foothill * 0.52);

		// Warm rosy-amber alpine alpenglow kissing sunlit snow summits at golden hour!
		float high_peak = smoothstep(12.0, 52.0, v_world_pos.y);
		vec3 glow_col = mix(vec3(1.0, 0.52, 0.36), sun_color * vec3(1.16, 0.78, 0.58), 0.5);
		float sun_pos = max(sun_facing, 0.0);
		mtn_col = mix(mtn_col, mtn_col * glow_col * 1.15, alpenglow * snow_mask * high_peak * (0.28 + 0.72 * sun_pos));

		// Crisp moonlit silver-blue snow faces contrasting against dark midnight granite at night!
		float night_f = 1.0 - smoothstep(0.05, 0.30, daylight);
		vec3 night_peak = mix(vec3(0.050, 0.088, 0.165), vec3(0.135, 0.205, 0.320), sun_lit) * snow_mask * (0.34 + 0.66 * high_peak)
			+ vec3(0.012, 0.020, 0.036) * (1.0 - snow_mask);

		// Cold blue-violet aerial perspective separating far alpine ridges from dark foreground shoreline spruces!
		float dist_haze = smoothstep(200.0, 440.0, dist) * (0.34 + 0.22 * snow_amount);
		float valley_mist = (1.0 - smoothstep(-1.0, 28.0, v_world_pos.y)) * (0.28 + 0.18 * snow_amount);
		vec3 day_aerial = mix(fog_color * 0.88, vec3(0.50, 0.62, 0.82), 0.46);
		vec3 night_aerial = mix(fog_color, vec3(0.028, 0.054, 0.125), 0.48);
		vec3 atmo_col = mix(night_aerial, day_aerial, daylight);
		atmo_col = mix(atmo_col, glow_col * 0.72, alpenglow * 0.46);
		float haze_t = clamp(max(dist_haze, valley_mist * 0.64), 0.0, 0.58);

		final_col = mix(mtn_col, atmo_col, haze_t);
		final_emission = night_peak * night_f * (1.0 - haze_t * 0.40)
			+ glow_col * (alpenglow * snow_mask * high_peak * sun_pos * 0.24);
		final_rough = mix(rock_rough, mix(0.80, 0.64, sun_lit), snow_mask);
		final_ao = mix(rock_ao * 0.82, mix(0.74, snow_ao, sun_lit), snow_mask);
		final_spec = mix(0.16, 0.28, snow_mask);
		if (use_rock_textures && !low_detail && snow_mask < 0.5) {
			world_n = triplanar_normal(rock_normal_tex, v_world_pos * rock_uv_scale, tw, world_n, 0.60);
		}
	} else {
		// Valley floor snowfield + gentle rocky outcrops + dark glacial submerged lakebed.
		float rock_mask = 1.0 - smoothstep(0.46, 0.72, slope + (drift_h - 0.5) * 0.16);
		vec3 land_col = mix(snow_col, rock_col, rock_mask);
		float land_rough = mix(snow_rough, rock_rough, rock_mask);
		float land_ao = mix(snow_ao, rock_ao, rock_mask);

		vec3 bed_col = mix(vec3(0.022, 0.036, 0.050), vec3(0.058, 0.078, 0.098), drift_h);
		float above_lake = smoothstep(lake_level - 0.30, lake_level + 0.22, v_world_pos.y + (drift_h - 0.5) * 0.16);
		vec3 col = mix(bed_col, land_col, above_lake);

		float far_fog = smoothstep(95.0, 210.0, dist) * (0.38 + 0.24 * snow_amount);
		vec3 atmo_col = mix(fog_color, sky_tint, 0.25);
		col = mix(col, atmo_col, far_fog);

		final_col = col;
		final_rough = mix(0.86, clamp(land_rough - sparkle * 0.30, 0.18, 0.92), above_lake);
		final_ao = mix(0.65, land_ao, above_lake);
		final_spec = mix(0.22, 0.42 + sparkle * 0.40, above_lake);
		final_sss = mix(vec3(0.06, 0.12, 0.22), vec3(0.24, 0.34, 0.48), daylight) * above_lake * (1.0 - rock_mask) * 0.30;
		final_emission = vec3(0.85, 0.92, 1.0) * sparkle * above_lake * (1.0 - rock_mask) * 0.42;

		if (!low_detail) {
			if (use_snow_textures && rock_mask < 0.5) {
				world_n = triplanar_normal(snow_normal_tex, v_world_pos * snow_uv_scale, tw, wn, 0.62);
			} else if (use_rock_textures && rock_mask >= 0.5) {
				world_n = triplanar_normal(rock_normal_tex, v_world_pos * rock_uv_scale, tw, wn, 0.72);
			} else {
				world_n = normalize(wn + vec3(-snow_grad.x, 0.0, -snow_grad.y) * (0.48 * above_lake));
			}
		}
	}

	NORMAL = normalize((VIEW_MATRIX * vec4(world_n, 0.0)).xyz);
	ALBEDO = max(final_col, vec3(0.0));
	EMISSION = max(final_emission, vec3(0.0));
	BACKLIGHT = max(final_sss, vec3(0.0));
	AO = clamp(final_ao, 0.25, 1.0);
	ROUGHNESS = clamp(final_rough, 0.14, 0.96);
	SPECULAR = clamp(final_spec, 0.08, 0.88);
	METALLIC = 0.0;
}
