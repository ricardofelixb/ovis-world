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
uniform float ocean_level = -36.0;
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

	// Organic domain-warped karst limestone strata & high-frequency vertical cleavage (ZERO regular grids!).
	vec2 p_side = vec2(v_world_pos.x * 0.68 + v_world_pos.z * 0.73, v_world_pos.y);
	float warp_a = fbm(p_side * 0.048 + vec2(2.1, -3.7)) * 5.8;
	float warp_b = fbm(p_side * 0.11 - vec2(4.3, 1.8)) * 2.4;
	vec3 strata_g = vnoise_grad(vec2(p_side.x * 0.11 + warp_b * 0.30, (p_side.y + warp_a) * 0.52));
	vec3 cleave_g = low_detail ? vec3(0.5, 0.0, 0.0) : vnoise_grad(vec2(p_side.x * 0.42 + warp_a * 0.16, p_side.y * 0.14));
	vec3 fine_g = low_detail ? vec3(0.5, 0.0, 0.0) : vnoise_grad(vec2(p_side.x * 1.35 + warp_b * 0.8, (p_side.y + warp_a * 0.4) * 2.25));
	vec3 grain_g = low_detail ? vec3(0.5, 0.0, 0.0) : vnoise_grad(v_world_pos.xz * 3.8 + vec2(v_world_pos.y * 4.2, -1.7));
	float crag = low_detail ? 0.5 : ridged_fbm(vec2(p_side.x * 0.18 + warp_b * 0.32, p_side.y * 0.16));
	float v_cleave = low_detail ? 0.5 : ridged_fbm(vec2(p_side.x * 0.36 + warp_a * 0.18, p_side.y * 0.085));

	// Physically grounded linear-space Mediterranean karst limestone palette (warm honey-travertine,
	// weathered buff-limestone, warm sienna streaks, deep fissure crevices — NEVER blown-out white!).
	vec3 lime_crevice = vec3(0.052, 0.048, 0.046);
	vec3 lime_grey = vec3(0.165, 0.155, 0.140);
	vec3 lime_buff = vec3(0.295, 0.255, 0.202);
	vec3 lime_ochre = vec3(0.285, 0.182, 0.105);

	float tone = clamp(strata_g.x * 0.42 + crag * 0.34 + fine_g.x * 0.16 + grain_g.x * 0.08, 0.0, 1.0);
	vec3 rock = mix(lime_grey, lime_buff, smoothstep(0.24, 0.78, tone));
	float crevice_mask = smoothstep(0.18, 0.58, v_cleave * 0.56 + crag * 0.44);
	rock = mix(lime_crevice, rock, 0.28 + 0.72 * crevice_mask);

	// Warm iron-rich ochre/terracotta mineral veining along weathered karst cliff faces!
	float ochre_n = fbm(vec2(p_side.x * 0.075 - 1.9, p_side.y * 0.14 + 3.4));
	rock = mix(rock, lime_ochre, smoothstep(0.46, 0.78, ochre_n) * 0.54);

	float rock_rough = 0.90 - 0.12 * fine_g.x;
	float ao = (0.48 + 0.52 * crevice_mask) * clamp(v_vcol.r, 0.46, 1.0);
	vec3 world_n = wn;

	if (use_rock_textures && surface_mode != 1) {
		if (surface_mode == 0) {
			// Dual non-harmonic rotated triplanar blend breaks macro tile repetition on wide cliff slopes.
			vec3 uvw_a = v_world_pos * 0.11;
			float ca = 0.7986;
			float sa = 0.6018;
			vec3 rot_p = vec3(v_world_pos.x * ca - v_world_pos.z * sa, v_world_pos.y, v_world_pos.x * sa + v_world_pos.z * ca);
			vec3 uvw_b = rot_p * 0.23;
			float blend = smoothstep(0.28, 0.72, fbm(v_world_pos.xz * 0.042 + vec2(3.1, -5.4)));
			vec4 rtex = mix(project_triplanar(rock_albedo_tex, uvw_a, tw), project_triplanar(rock_albedo_tex, uvw_b, tw), blend * 0.52);
			rock = mix(rock, rtex.rgb * 0.68, 0.66);
			rock_rough = mix(rock_rough, clamp(rtex.a, 0.48, 0.96), 0.72);
			if (use_rock_ao) {
				float ao_a = project_triplanar(rock_ao_tex, uvw_a, tw).r;
				float ao_b = project_triplanar(rock_ao_tex, uvw_b, tw).r;
				ao *= mix(ao_a, ao_b, blend * 0.52);
			}
			if (!low_detail) {
				vec3 na = triplanar_normal(rock_normal_tex, uvw_a, tw, wn, 0.68);
				vec3 nb = triplanar_normal(rock_normal_tex, uvw_b, tw, wn, 0.46);
				world_n = normalize(mix(na, nb, blend * 0.48));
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
			-(strata_g.y * 0.42 + cleave_g.y * 0.44 + fine_g.y * 0.28 + grain_g.y * 0.14),
			-(strata_g.z * 0.46 + fine_g.z * 0.24),
			-(strata_g.y * 0.36 + cleave_g.y * 0.38 + fine_g.y * 0.24 + grain_g.z * 0.14)
		);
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
		// Lush dark Mediterranean pine-maquis & wild olive hillsides crowning cliff plateaus & slopes!
		float scrub_n = fbm(v_world_pos.xz * 0.075 + vec2(4.2, -1.9));
		float scrub_detail = low_detail ? 0.5 : vnoise_grad(v_world_pos.xz * 0.65).x;
		float above_sea = smoothstep(ocean_level + 5.0, ocean_level + 16.0, v_world_pos.y);
		float slope_cover = smoothstep(0.28, 0.60, wn.y + (scrub_n - 0.44) * 0.36) * above_sea;
		vec3 maquis_deep = vec3(0.036, 0.072, 0.032);
		vec3 maquis_olive = vec3(0.095, 0.132, 0.062);
		vec3 terra_soil = vec3(0.21, 0.155, 0.102);
		vec3 veg_col = mix(terra_soil, mix(maquis_deep, maquis_olive, scrub_detail), smoothstep(0.22, 0.58, scrub_n));
		col = mix(col, veg_col, slope_cover * 0.92);
		rough = mix(rough, 0.94, slope_cover * 0.80);

		// Pale warm limestone pebble/sand cove beach & shallow seabed near OCEAN_LEVEL!
		float beach_mask = (1.0 - smoothstep(ocean_level - 1.2, ocean_level + 2.2, v_world_pos.y)) * smoothstep(0.32, 0.76, wn.y);
		vec3 sand_col = vec3(0.42, 0.37, 0.29);
		col = mix(col, sand_col, beach_mask * 0.82);

		// Attenuate rock normal perturbation and rock crevice AO where maquis vegetation or cove sand dominates.
		float soft_mask = clamp(slope_cover * 0.90 + beach_mask * 0.78, 0.0, 0.94);
		world_n = normalize(mix(world_n, wn, soft_mask));
		ao = mix(ao, 0.86 + 0.14 * scrub_detail, slope_cover * 0.75);
	}

	// Wet wave-splash darkening along sea waterline (OCEAN_LEVEL..OCEAN_LEVEL+2.2m) & rain wetness!
	float splash_zone = 1.0 - smoothstep(ocean_level - 0.4, ocean_level + 2.4, v_world_pos.y + (strata_g.x - 0.5) * 0.6);
	float wetness = clamp(max(splash_zone * 0.88, rain_amount * 0.55), 0.0, 0.92);
	col *= mix(1.0, 0.44, wetness);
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
