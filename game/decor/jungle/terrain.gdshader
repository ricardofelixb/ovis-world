shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D ao_tex : filter_linear_mipmap, repeat_enable;
uniform bool use_textures = false;
uniform bool use_ao = false;
// Default metric tiling matches Track F's 1.3m jungle_ground tile (1.0 / 1.3 = 0.7692 UV/m).
uniform float tex_scale = 0.7692;

uniform float rain = 0.0;
uniform float daylight = 1.0;
uniform float dusk = 0.0;
uniform float cloud = 0.0;
uniform float river_level = -2.2;
uniform bool low_detail = false;
uniform bool is_ridge = false;

varying vec3 v_world_pos;
varying vec3 v_world_normal;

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
		p = p * 2.05 + vec2(11.1, 4.7);
		a *= 0.5;
	}
	return v;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	vec3 wn = normalize(v_world_normal);
	float dist = length(v_world_pos.xz);

	if (is_ridge) {
		// Distant atmospheric misty rainforest mountain ridges.
		float canopy_tex = fbm(v_world_pos.xz * 0.045);
		vec3 jungle_far = mix(vec3(0.04, 0.11, 0.07), vec3(0.09, 0.20, 0.11), canopy_tex);
		vec3 haze_day = vec3(0.46, 0.62, 0.60);
		vec3 haze_dusk = vec3(0.58, 0.42, 0.36);
		vec3 haze_night = vec3(0.03, 0.055, 0.085);
		vec3 haze = mix(haze_night, mix(haze_day, haze_dusk, dusk * 0.65), daylight);
		haze = mix(haze, haze * 0.78, max(cloud, rain) * 0.45);
		float fog_t = smoothstep(75.0, 290.0, dist) * (0.62 + 0.25 * rain);
		float valley_mist = (1.0 - smoothstep(4.0, 48.0, v_world_pos.y)) * (0.35 + 0.30 * rain);
		vec3 col = mix(jungle_far * (0.14 + 0.86 * daylight), haze, clamp(max(fog_t, valley_mist), 0.0, 0.92));
		ALBEDO = max(col, vec3(0.0));
		ROUGHNESS = 0.96;
		SPECULAR = 0.1;
	} else {
		float macro = fbm(v_world_pos.xz * 0.14);
		float detail = low_detail ? 0.5 : fbm(v_world_pos.xz * 1.35);
		float pebbles = low_detail ? 0.5 : vnoise(v_world_pos.xz * 5.8);
		float litter = low_detail ? 0.5 : vnoise(v_world_pos.xz * 12.5 + vec2(3.7, 9.1));

		// Sub-riverbed dark volcanic sand & river cobbles (visible through clear emerald water).
		vec3 bed_col = mix(vec3(0.045, 0.042, 0.036), vec3(0.115, 0.102, 0.072), pebbles * 0.65 + detail * 0.35);
		// Deep earthy rainforest humus soil, fallen leaf litter & rich velvet forest moss.
		vec3 soil_col = mix(vec3(0.048, 0.036, 0.022), vec3(0.095, 0.072, 0.042), detail * 0.65 + litter * 0.35);
		vec3 moss_col = mix(vec3(0.042, 0.115, 0.032), vec3(0.105, 0.205, 0.052), macro * 0.55 + detail * 0.45);
		vec3 cliff_col = mix(vec3(0.052, 0.054, 0.050), vec3(0.11, 0.105, 0.095), detail);

		float slope = clamp(wn.y, 0.0, 1.0);
		float moss_mix = smoothstep(0.28, 0.76, macro * 0.62 + detail * 0.38) * smoothstep(0.62, 0.88, slope);
		vec3 land_col = mix(soil_col, moss_col, moss_mix);
		float rock_mask = 1.0 - smoothstep(0.50, 0.78, slope);
		float base_rough = 0.92 - 0.08 * rock_mask;
		float ao = 1.0;

		if (use_textures) {
			vec2 g_uv = v_world_pos.xz * tex_scale;
			vec4 tex = texture(albedo_tex, g_uv);
			land_col = mix(land_col, tex.rgb, 0.75);
			base_rough = mix(base_rough, tex.a, 0.80);
			if (use_ao) {
				ao = texture(ao_tex, g_uv).r;
			}
			if (!low_detail) {
				NORMAL_MAP = vec3(texture(normal_tex, g_uv).rg, 1.0);
				NORMAL_MAP_DEPTH = 0.90;
			}
		} else if (!low_detail) {
			float relief = detail * 0.015 + pebbles * 0.008 + litter * 0.004;
			vec3 dx = dFdx(VERTEX);
			vec3 dy = dFdy(VERTEX);
			vec3 s = cross(dy, NORMAL);
			vec3 r = cross(NORMAL, dx);
			float det = dot(dx, s);
			if (abs(det) > 1e-6) {
				vec3 grad = dFdx(relief) * s + dFdy(relief) * r;
				vec3 pert = (sign(det) * grad) / abs(det);
				float plen = length(pert);
				if (plen > 0.65) {
					pert *= 0.65 / plen;
				}
				NORMAL = normalize(NORMAL - pert);
			}
		}

		// Steep banks expose dark volcanic rock.
		land_col = mix(land_col, cliff_col, rock_mask);

		// Smooth riverbed-to-bank transition around river_level (-2.2m).
		float above_bed = smoothstep(river_level - 0.25, river_level + 0.65, v_world_pos.y + (macro - 0.5) * 0.35);
		vec3 col = mix(bed_col, land_col, above_bed);

		// Wet shoreline darkening + rain wetness.
		float wet_shore = 1.0 - smoothstep(river_level - 0.1, river_level + 1.05, v_world_pos.y + (detail - 0.5) * 0.25);
		float wetness = clamp(max(wet_shore, rain * 0.82), 0.0, 1.0);
		col *= mix(1.0, 0.54, wetness);

		// Gentle distance haze blending outer valley terrain into mountain ridges.
		vec3 haze_day = vec3(0.36, 0.50, 0.46);
		vec3 haze_dusk = vec3(0.52, 0.36, 0.30);
		vec3 haze_night = vec3(0.02, 0.04, 0.065);
		vec3 haze = mix(haze_night, mix(haze_day, haze_dusk, dusk * 0.65), daylight);
		float far_fog = smoothstep(55.0, 150.0, dist) * (0.48 + 0.22 * rain);
		col = mix(col, haze, far_fog);

		ALBEDO = max(col, vec3(0.0));
		AO = clamp(ao, 0.25, 1.0);
		ROUGHNESS = mix(base_rough, 0.36, wetness);
		SPECULAR = mix(0.26, 0.52, wetness);
		METALLIC = 0.0;
	}
}
