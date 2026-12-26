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

uniform sampler2D shelter_tex : hint_default_black, filter_linear_mipmap, repeat_disable;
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
varying float snow_load;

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
	snow_load = INSTANCE_CUSTOM.y;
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
	vec3 snow_shadow_tint = mix(vec3(0.32, 0.44, 0.64), vec3(0.50, 0.62, 0.78), daylight);
	vec3 snow_crest_tint = mix(vec3(0.64, 0.74, 0.88), vec3(0.73, 0.78, 0.85), daylight);
	vec3 snow_col = mix(snow_shadow_tint, snow_crest_tint, smoothstep(0.20, 0.84, drift_h));
	float snow_rough = mix(0.78, 0.60, drift_h);
	float snow_ao = 1.0;

	if (use_snow_textures) {
		vec3 suvw = v_world_pos * snow_uv_scale;
		vec4 stex = project_triplanar(snow_albedo_tex, suvw, tw);
		snow_col = mix(snow_col, stex.rgb * mix(vec3(0.68, 0.76, 0.88), vec3(0.75, 0.80, 0.86), daylight), 0.74);
		snow_rough = mix(snow_rough, clamp(stex.a, 0.44, 0.92), 0.75);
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

	// At massif distances, sample whole slabs rather than subpixel gravel.
	vec3 ruvw = v_world_pos * rock_uv_scale * (surface_mode == 1 ? 0.15 : 1.0);
	if (use_rock_textures) {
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
		// Snow catches on exposed crowns while the lower tiers stay in shade.
		float load = clamp(0.14 + 0.64 * snow_load + 0.28 * snow_amount, 0.0, 1.0);
		ledge_col *= mix(vec3(0.13, 0.22, 0.35), vec3(0.86), load * pillow_ao);
		final_col = mix(ledge_col, tree_haze_col, tree_haze * 0.48);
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
		vec3 sky_fill = vec3(0.072, 0.125, 0.196) * (daylight + 0.13 * (1.0 - daylight));
		final_emission = sky_fill * (0.22 + 0.78 * up_slope) * pillow_ao
			+ vec3(0.82, 0.90, 1.0) * sparkle * 0.30;
	} else if (surface_mode == 1) {
		// Fractures run down the face and cross thinner beds of tilted stone.
		// Keep the grain fixed to the rock, including when the camera moves.
		vec3 p = v_world_pos;
		float altitude = smoothstep(38.0, 155.0, p.y);
		float timber = 1.0 - smoothstep(34.0, 66.0, p.y + 12.0 * crag_r);
		vec2 grain = p.xz + vec2(0.28, -0.42) * p.y;
		float gullies = ridged_fbm(grain * vec2(0.19, 0.036) + crag_r * 0.85);
		float beds = low_detail ? crag_r : ridged_fbm(vec2(p.z + p.x, p.y + 0.32 * p.x) * vec2(0.09, 0.34));
		vec3 fracture = vnoise_grad(grain * vec2(0.38, 0.16) + crag_r * 1.4);
		vec3 stone_n = normalize(wn + vec3(fracture.y, 0.5 * fracture.z, -0.38 * fracture.y) * 0.46);
		if (use_rock_textures && !low_detail) {
			stone_n = triplanar_normal(rock_normal_tex, ruvw, tw, stone_n, 1.35);
		}

		// Snow fills sheltered chutes first. Break the snow line on individual ledges,
		// then soften subpixel seams instead of letting them flicker during a walk.
		float shelter = (gullies - 0.46) * 1.16 + (beds - 0.46) * 0.62 + (detail_r - 0.5) * 0.60;
		float deposit = mix(slope, stone_n.y, 0.58) + shelter + 0.53 * altitude + 0.09 * snow_amount;
		float edge = clamp(fwidth(deposit) * 0.48, 0.045, 0.22);
		float cover = smoothstep(1.02 - edge, 1.02 + edge, deposit) * (1.0 - 0.96 * timber);
		world_n = normalize(mix(stone_n, wn, 0.80 * cover));

		float lit = smoothstep(-0.12, 0.62, dot(world_n, sun_direction));
		vec3 ice = snow_col * mix(vec3(0.36, 0.59, 0.92), vec3(1.30, 1.24, 1.15), lit);
		vec3 granite = rock_col * vec3(0.64, 0.79, 1.0) * (0.20 + 0.83 * beds + 0.36 * lit);
		vec3 treeline = vec3(0.024, 0.045, 0.052) * (0.25 + detail_r + beds);
		vec3 surface = mix(mix(granite, treeline, timber), ice, cover);
		vec3 glow = sun_color * vec3(1.0, 0.50, 0.30) * alpenglow * lit * altitude;
		vec3 moon = vec3(0.029, 0.053, 0.10) * (1.0 - smoothstep(0.04, 0.32, daylight)) * (0.25 + slope);

		// Extinguish the lit surface and add scattered skylight independently of its
		// normal and AO. Cold air pools between the spurs, thinning toward the peaks.
		float path = max(length(CAMERA_POSITION_WORLD - p) - 145.0, 0.0);
		float density = mix(0.00084, 0.00019, altitude) + snow_amount * 0.0019;
		float mist = (1.0 - smoothstep(0.06, 0.26, p.y / dist)) * smoothstep(350.0, 550.0, dist);
		float transmission = exp(-path * density - mist * 1.14);
		vec3 air = mix(fog_color, sky_tint, 0.70) * vec3(0.58, 0.84, 1.12) * mix(0.45, 0.68, daylight);
		final_col = surface * transmission;
		final_emission = air * (1.0 - transmission) + (moon + glow * 0.36) * cover * transmission;
		final_rough = mix(rock_rough, snow_rough, cover);
		final_ao = mix(rock_ao, snow_ao, cover);
		final_spec = mix(0.12, 0.23, cover) * transmission;
	} else {
		// Valley floor snowfield + gentle rocky outcrops + dark glacial submerged lakebed.
		float rock_mask = 1.0 - smoothstep(0.46, 0.72, slope + (drift_h - 0.5) * 0.16);
		// Keep shade on the lee side of each drift under the bright cabin exposure.
		float windward = smoothstep(-0.24, 0.28, dot(wn.xz - snow_grad, sun_direction.xz));
		float crest = smoothstep(0.22, 0.82, drift_h) * 0.32 + 0.68 * windward;
		vec3 powder = mix(vec3(0.15, 0.25, 0.43), vec3(0.91, 0.88, 0.84), crest);
		vec3 land_col = mix(snow_col * powder, rock_col, rock_mask);
		float land_rough = mix(snow_rough, rock_rough, rock_mask);
		float land_ao = mix(snow_ao, rock_ao, rock_mask);

		vec3 bed_col = mix(vec3(0.022, 0.036, 0.050), vec3(0.058, 0.078, 0.098), drift_h);
		float above_lake = smoothstep(lake_level - 0.30, lake_level + 0.22, v_world_pos.y + (drift_h - 0.5) * 0.16);
		vec3 col = mix(bed_col, land_col, above_lake);

		vec2 shade_uv = v_world_pos.xz / vec2(textureSize(shelter_tex, 0)) + 0.5;
		float shelter = texture(shelter_tex, shade_uv).r;
		float woodland = smoothstep(28.0, 70.0, dist);
		col *= mix(vec3(1.0), vec3(0.07, 0.18, 0.33), shelter * (0.54 + 0.46 * woodland));
		col *= 1.0 - 0.36 * woodland;
		float far_fog = smoothstep(95.0, 210.0, dist) * (0.09 + 0.28 * snow_amount);
		vec3 atmo_col = mix(fog_color, sky_tint, 0.25);
		col = mix(col, atmo_col, far_fog);

		final_col = col;
		final_rough = mix(0.86, clamp(land_rough - sparkle * 0.30, 0.18, 0.92), above_lake);
		final_ao = mix(0.65, land_ao, above_lake);
		final_spec = mix(0.22, 0.24 + sparkle * 0.40, above_lake);
		final_sss = mix(vec3(0.06, 0.12, 0.22), vec3(0.24, 0.34, 0.48), daylight) * above_lake * (1.0 - rock_mask) * 0.30;
		// Reflected skylight keeps snow blue when the last direct light leaves the shore.
		vec3 bounce = vec3(0.043, 0.068, 0.112) * (alpenglow + 0.14 * (1.0 - daylight));
		final_emission = (bounce + vec3(0.85, 0.92, 1.0) * sparkle * 0.22 * (1.0 - snow_amount))
			* above_lake * (1.0 - rock_mask) * (1.0 - 0.62 * shelter);

		if (!low_detail) {
			if (use_snow_textures && rock_mask < 0.5) {
				vec3 ripple = normalize(wn - vec3(snow_grad.x, 0.0, snow_grad.y));
				world_n = triplanar_normal(snow_normal_tex, v_world_pos * snow_uv_scale, tw, ripple, 0.90);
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
