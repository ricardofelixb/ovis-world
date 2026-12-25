shader_type spatial;
render_mode unshaded, fog_disabled;

uniform float hour = 14.0;
uniform float rain : hint_range(0.0, 1.0) = 0.0;
uniform float cloud : hint_range(0.0, 1.0) = 0.0;
uniform bool still = false;
uniform bool dim = false;
uniform bool low_detail = false;
uniform vec3 sun_direction = vec3(0.0, 0.7, -0.7);
uniform float daylight_u = 1.0;
uniform float dusk_u = 0.0;
uniform vec3 light_dir_u = vec3(0.0, 0.7, -0.7);

varying flat vec4 traits;
varying vec3 world_pos;
varying vec3 world_normal;
varying vec4 v_color;
varying vec3 local_pos;
varying flat float clock;

float hash(vec2 p) {
	vec3 a = fract(p.xyx * vec3(0.1031, 0.1030, 0.0973));
	a += dot(a, a.yzx + 33.33);
	return fract((a.x + a.y) * a.z);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 t = smoothstep(vec2(0.0), vec2(1.0), fract(p));
	return mix(
		mix(hash(i), hash(i + vec2(1.0, 0.0)), t.x),
		mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), t.x),
		t.y
	);
}

void vertex() {
	traits = INSTANCE_CUSTOM;
	v_color = COLOR;
	local_pos = VERTEX;
	clock = still ? 0.0 : TIME;

	int kind = int(traits.x + 0.5);
	float phase = traits.y * 6.2831853;
	vec3 anchor = MODEL_MATRIX[3].xyz;
	vec3 pos = VERTEX;

	if (!still && kind >= 1 && kind <= 4) {
		float gust = 1.0 + rain * 0.85;
		float wave = sin(clock * 1.35 + anchor.x * 0.14 + anchor.z * 0.11 + phase);
		float flutter = sin(clock * 2.9 + pos.x * 3.1 + pos.z * 2.7 + phase * 1.7);
		if (kind == 1) {
			// Gentle upper-trunk flex matching canopy sway.
			float flex = clamp(pos.y, 0.0, 1.0);
			flex *= flex * 0.022 * gust;
			pos.x += wave * flex;
			pos.z += cos(clock * 1.1 + phase) * flex * 0.65;
		} else if (kind == 2) {
			// Broadleaf canopy rustle.
			float sway = (0.045 * wave + 0.014 * flutter) * gust;
			pos.x += sway * (0.4 + max(0.0, pos.y + 0.3));
			pos.z += sway * 0.6;
			pos.y += flutter * 0.008 * gust;
		} else if (kind == 3) {
			// Tropical palm frond sweep, stronger toward frond tips.
			float reach = length(pos.xz);
			float bend = reach * reach * 0.065 * gust;
			pos.x += (wave * 0.75 + flutter * 0.25) * bend;
			pos.y -= abs(wave) * bend * 0.35 - flutter * 0.018 * reach * gust;
			pos.z += cos(clock * 1.2 + anchor.x * 0.1 + phase) * bend * 0.55;
		} else if (kind == 4) {
			// Delicate riverbank fern frond flutter.
			float reach = length(pos.xz);
			float sway = reach * 0.055 * gust;
			pos.x += (wave * 0.5 + flutter * 0.5) * sway;
			pos.y += flutter * 0.02 * reach * gust;
		}
	}

	vec4 wp = MODEL_MATRIX * vec4(pos, 1.0);
	world_pos = wp.xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	VERTEX = pos;
}

void fragment() {
	int kind = int(traits.x + 0.5);
	float seed = traits.y;
	bool is_ridge = (kind == 0 && v_color.a > 0.5);

	vec3 n = normalize(world_normal);
	vec3 view_dir = normalize(CAMERA_POSITION_WORLD - world_pos);
	float dist = length(world_pos - CAMERA_POSITION_WORLD);

	// Use sun above horizon during day, cool moonlight at night.
	bool night_mode = light_dir_u.y < 0.02;
	vec3 key_dir = normalize(night_mode ? vec3(-light_dir_u.x, max(0.32, -light_dir_u.y), -light_dir_u.z) : light_dir_u);
	float direct_vis = (1.0 - max(cloud, rain) * 0.72);
	float ndl = max(0.0, dot(n, key_dir));
	float wrap_ndl = max(0.0, (dot(n, key_dir) + 0.55) / 1.55);

	vec3 sun_col = mix(vec3(1.22, 0.76, 0.44), vec3(1.18, 1.12, 0.98), smoothstep(0.12, 0.72, daylight_u));
	sun_col += vec3(0.55, 0.18, 0.06) * dusk_u;
	vec3 moon_col = vec3(0.34, 0.48, 0.72);
	vec3 key_col = mix(moon_col, sun_col, daylight_u) * direct_vis;

	vec3 sky_top = mix(vec3(0.11, 0.18, 0.30), vec3(0.46, 0.68, 0.84), daylight_u);
	sky_top = mix(sky_top, vec3(0.24, 0.30, 0.38) * (0.55 + daylight_u * 1.1), cloud * 0.65);
	sky_top += vec3(0.46, 0.20, 0.10) * dusk_u;
	vec3 bounce_col = mix(vec3(0.065, 0.12, 0.14), vec3(0.20, 0.34, 0.20), daylight_u);
	bounce_col += vec3(0.24, 0.12, 0.05) * dusk_u;
	vec3 ambient = mix(bounce_col, sky_top, n.y * 0.45 + 0.55) * (0.72 + 0.38 * daylight_u);

	float n_fine = low_detail ? 0.5 : noise(world_pos.xz * 0.95 + world_pos.y * 0.45);
	float n_macro = noise(world_pos.xz * 0.14 + vec2(seed * 17.0, seed * 9.0));
	float n_vert = low_detail ? 0.5 : noise(vec2(world_pos.x * 0.55 + world_pos.z * 0.45, world_pos.y * 0.28));
	float bank_wet = smoothstep(-0.95, -2.25, world_pos.y);
	float wetness = clamp(rain * 0.82 + bank_wet * 0.75, 0.0, 1.0);

	vec3 albedo = vec3(0.14, 0.24, 0.11);
	float sss_weight = 0.0;
	float spec_strength = 0.06;
	float spec_power = 24.0;

	if (is_ridge) {
		// Layered distant rainforest mountains.
		float ring = v_color.r;
		float elev = v_color.g;
		float canopy_tex = 0.65 + 0.35 * noise(world_pos.xz * 0.028 + vec2(ring * 11.0));
		vec3 forest_low = vec3(0.055, 0.145, 0.085);
		vec3 forest_high = vec3(0.095, 0.205, 0.105);
		albedo = mix(forest_low, forest_high, elev) * canopy_tex;
		vec3 ridge_col = albedo * (ambient * 1.1 + key_col * (0.3 + 0.7 * wrap_ndl));
		// Mist veil increases progressively per distant ridge ring.
		vec3 mist_col = mix(vec3(0.055, 0.10, 0.165), vec3(0.64, 0.79, 0.84), daylight_u);
		mist_col = mix(mist_col, vec3(0.34, 0.40, 0.46) * (0.38 + daylight_u * 1.15), max(cloud, rain) * 0.72);
		mist_col += vec3(0.52, 0.20, 0.07) * dusk_u;
		float ridge_fog = clamp(0.36 + ring * 0.38 + rain * 0.16 - elev * 0.14, 0.22, 0.90);
		ridge_col = mix(ridge_col, mist_col, ridge_fog);
		ALBEDO = pow(max(ridge_col, vec3(0.0)), vec3(2.2));
	} else {
		if (kind == 0) {
			// Valley floor, mossy banks, muddy riverbed, basalt cliff walls.
			float wet_zone = v_color.r;
			float moss_zone = v_color.g;
			float rock_zone = v_color.b;
			float strata = noise(vec2(world_pos.x * 0.18 + world_pos.z * 0.14, world_pos.y * 0.62));
			vec3 mud = vec3(0.18, 0.15, 0.105) * (0.78 + 0.36 * n_fine);
			vec3 moss = mix(vec3(0.11, 0.28, 0.095), vec3(0.21, 0.41, 0.13), n_macro) * (0.82 + 0.32 * n_fine);
			vec3 basalt = mix(vec3(0.19, 0.21, 0.23), vec3(0.31, 0.32, 0.31), strata) * (0.76 + 0.42 * n_fine);
			albedo = mix(mud, moss, clamp(moss_zone, 0.0, 1.0));
			float cliff_mask = clamp(rock_zone + (1.0 - smoothstep(0.42, 0.78, n.y)) * 0.85, 0.0, 1.0);
			albedo = mix(albedo, basalt, cliff_mask);
			// Hanging tropical moss veins & lichen on steep wet cliff walls.
			float hang_moss = smoothstep(0.42, 0.78, n_vert) * smoothstep(-1.5, 11.0, world_pos.y);
			albedo = mix(albedo, moss * 0.95, hang_moss * 0.52);
			// Lush moss cap on horizontal basalt ledges.
			float ledge_moss = smoothstep(0.50, 0.84, n.y) * smoothstep(0.20, 0.72, n_macro) * (1.0 - wet_zone * 0.45);
			albedo = mix(albedo, moss * 1.08, ledge_moss * 0.78);
			wetness = clamp(wetness + wet_zone * 0.55, 0.0, 1.0);
			spec_strength = 0.08 + wetness * 0.24;
			spec_power = mix(18.0, 56.0, wetness);
		} else if (kind == 1) {
			// Tropical tree and palm bark (UV-mapped along trunk circumference and height).
			float rings = 0.5 + 0.5 * sin(local_pos.y * 54.0 + seed * 20.0);
			float grain = low_detail ? 0.5 : noise(vec2(UV.x * 24.0 + seed * 11.0, UV.y * 18.0));
			vec3 bark_a = vec3(0.25, 0.195, 0.14);
			vec3 bark_b = vec3(0.35, 0.28, 0.205);
			albedo = mix(bark_a, bark_b, seed * 0.65 + grain * 0.35) * (0.84 + 0.18 * rings);
			// Mossy trunk base.
			float base_moss = (1.0 - smoothstep(0.0, 0.34, local_pos.y)) * (0.45 + 0.55 * n_macro);
			albedo = mix(albedo, vec3(0.12, 0.28, 0.10), base_moss * 0.70);
			spec_strength = 0.05 + wetness * 0.16;
		} else if (kind == 2) {
			// Broadleaf tropical canopy crowns.
			float dapple = low_detail ? n_macro : (0.55 * n_fine + 0.45 * n_macro);
			vec3 deep_leaf = vec3(0.085, 0.245, 0.095);
			vec3 bright_leaf = vec3(0.21, 0.44, 0.14);
			vec3 warm_tip = vec3(0.31, 0.48, 0.15);
			albedo = mix(deep_leaf, bright_leaf, clamp(seed * 0.55 + dapple * 0.55, 0.0, 1.0));
			albedo = mix(albedo, warm_tip, smoothstep(0.32, 0.85, n.y) * 0.42);
			// Interior crown AO.
			float crown_ao = 0.64 + 0.36 * smoothstep(-0.35, 0.55, local_pos.y);
			albedo *= crown_ao;
			sss_weight = 0.60;
			spec_strength = 0.09 + wetness * 0.24;
			spec_power = mix(20.0, 48.0, wetness);
		} else if (kind == 3) {
			// Tropical palm fronds with warm sunlit chartreuse highlights.
			float reach = clamp(length(local_pos.xz) * 0.65, 0.0, 1.0);
			vec3 frond_base = vec3(0.115, 0.30, 0.095);
			vec3 frond_tip = vec3(0.29, 0.49, 0.15);
			albedo = mix(frond_base, frond_tip, reach * 0.72 + seed * 0.28) * (0.85 + 0.26 * n_fine);
			sss_weight = 0.75;
			spec_strength = 0.14 + wetness * 0.28;
			spec_power = mix(24.0, 64.0, wetness);
		} else if (kind == 4) {
			// Riverbank ferns and broad tropical undergrowth.
			float reach = clamp(length(local_pos.xz) * 0.85, 0.0, 1.0);
			vec3 fern_deep = vec3(0.075, 0.26, 0.095);
			vec3 fern_tip = vec3(0.24, 0.46, 0.135);
			albedo = mix(fern_deep, fern_tip, reach * 0.68 + seed * 0.25) * (0.82 + 0.32 * n_fine);
			sss_weight = 0.65;
			spec_strength = 0.11 + wetness * 0.25;
		} else {
			// Mossy river boulders, basalt cliff buttresses, stepping stones.
			float crack = noise(world_pos.xz * 1.15 + vec2(world_pos.y * 0.85, seed * 13.0));
			float strata = noise(vec2(world_pos.x * 0.35 + seed * 7.0, world_pos.y * 1.4));
			vec3 dark_stone = vec3(0.16, 0.18, 0.20);
			vec3 warm_stone = vec3(0.29, 0.30, 0.28);
			albedo = mix(dark_stone, warm_stone, seed * 0.45 + crack * 0.35 + strata * 0.20);
			float moss_cap = smoothstep(0.32, 0.76, n.y) * smoothstep(-2.0, -1.1, world_pos.y);
			moss_cap *= (0.45 + 0.55 * n_macro);
			float side_moss = smoothstep(0.52, 0.82, n_vert) * smoothstep(-1.4, 8.0, world_pos.y) * 0.45;
			albedo = mix(albedo, vec3(0.125, 0.31, 0.105) * (0.8 + 0.35 * n_fine), clamp(moss_cap * 0.84 + side_moss, 0.0, 0.88));
			spec_strength = 0.10 + wetness * 0.32;
			spec_power = mix(22.0, 72.0, wetness);
		}

		// Rain and river spray darken stone/bark/soil and heighten specular sheen.
		albedo *= mix(1.0, 0.78, wetness * (kind >= 2 && kind <= 4 ? 0.38 : 0.78));

		vec3 col = albedo * (ambient + key_col * (kind >= 2 && kind <= 4 ? wrap_ndl : mix(wrap_ndl, ndl, 0.45)));

		// Subtle luminous mist bounce from the waterfall cascades onto flanking wet basalt.
		float wf_d = length(world_pos - vec3(-1.0, 4.5, -29.0));
		float wf_bounce = exp(-wf_d * 0.11);
		col += albedo * mix(vec3(0.22, 0.34, 0.48), vec3(0.42, 0.64, 0.68), daylight_u) * wf_bounce * 0.42;

		// Backlit subsurface leaf glow during sunlit hours and golden hour.
		if (sss_weight > 0.01 && daylight_u > 0.02) {
			float back = pow(max(0.0, dot(view_dir, -key_dir)), 3.0);
			vec3 sss_tint = mix(vec3(0.75, 0.42, 0.12), vec3(0.45, 0.62, 0.14), daylight_u);
			col += albedo * sss_tint * (0.28 + 0.95 * back) * sss_weight * direct_vis * (daylight_u + dusk_u * 0.7);
		}

		// Wet Fresnel sky gleam + key specular highlight.
		vec3 hv = key_dir + view_dir;
		vec3 half_v = hv / max(length(hv), 1e-4);
		float fresnel = pow(1.0 - clamp(dot(n, view_dir), 0.0, 1.0), 4.0);
		float spec = pow(max(0.0, dot(n, half_v)), spec_power) * spec_strength;
		col += key_col * spec * (dim ? 0.45 : 1.0);
		col += sky_top * fresnel * (0.08 + 0.26 * wetness) * (0.35 + 0.65 * daylight_u);

		// Subtle warm pavilion lantern spill on nearby foliage & riverbanks at night.
		float night_amt = 1.0 - smoothstep(0.15, 0.75, daylight_u);
		if (night_amt > 0.01) {
			vec2 to_pav = max(abs(world_pos.xz - vec2(-6.0, 0.0)) - vec2(22.0, 8.5), vec2(0.0));
			float pav_dist = length(to_pav);
			float lantern = exp(-pav_dist * 0.12) * smoothstep(-4.0, 0.8, world_pos.y) * (1.0 - smoothstep(2.5, 9.0, world_pos.y));
			col += albedo * vec3(1.15, 0.68, 0.30) * lantern * night_amt * 0.85;
		}

		// Tropical valley humidity haze & aerial perspective.
		vec3 haze = mix(vec3(0.055, 0.10, 0.165), vec3(0.60, 0.76, 0.82), daylight_u);
		haze = mix(haze, vec3(0.32, 0.38, 0.44) * (0.35 + daylight_u * 1.15), max(cloud, rain) * 0.72);
		haze += vec3(0.48, 0.18, 0.06) * dusk_u;
		float valley_mist = 1.0 - smoothstep(-2.0, 20.0, world_pos.y);
		float density = 0.0042 + cloud * 0.0018 + rain * 0.0048 + valley_mist * 0.0022;
		float veil = clamp(1.0 - exp(-max(0.0, dist - 14.0) * density), 0.0, 0.88);
		col = mix(col, haze, veil);

		ALBEDO = pow(max(col, vec3(0.0)), vec3(2.2));
	}
}
