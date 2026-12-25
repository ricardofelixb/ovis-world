shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D ao_tex : filter_linear_mipmap, repeat_enable;
uniform bool use_textures = false;
uniform bool use_ao = false;

uniform vec3 rock_dark : source_color = vec3(0.075, 0.078, 0.076);
uniform vec3 rock_mid : source_color = vec3(0.165, 0.158, 0.142);
uniform vec3 moss_rich : source_color = vec3(0.11, 0.25, 0.075);
uniform vec3 moss_bright : source_color = vec3(0.21, 0.36, 0.10);
uniform float moss_amount = 0.72;
uniform float uv_tiling = 1.0;

uniform float rain = 0.0;
uniform float daylight = 1.0;
uniform float cloud = 0.0;
uniform float river_level = -2.2;
uniform vec2 plunge_pos = vec2(0.2, -26.5);
uniform float splash_radius = 12.5;
uniform bool low_detail = false;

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
		p = p * 2.08 + vec2(7.3, 13.1);
		a *= 0.5;
	}
	return v;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

// Project from three axes to keep texel density on vertical cuts, rounded
// boulders and overhangs. Blend the normal slopes in world space.
vec4 project_rock(sampler2D tex, vec3 p, vec3 weight) {
	return texture(tex, p.zy) * weight.x + texture(tex, p.xz) * weight.y + texture(tex, p.xy) * weight.z;
}

vec3 rock_normal(vec3 p, vec3 weight, vec3 n) {
	vec2 x = texture(normal_tex, p.zy).rg * 2.0 - 1.0;
	vec2 y = texture(normal_tex, p.xz).rg * 2.0 - 1.0;
	vec2 z = texture(normal_tex, p.xy).rg * 2.0 - 1.0;
	vec3 slope = vec3(0.0, -x.y, x.x) * weight.x + vec3(y.x, 0.0, -y.y) * weight.y + vec3(z.x, -z.y, 0.0) * weight.z;
	return normalize(n + 0.88 * (slope - dot(n, slope) * n));
}

void fragment() {
	vec3 wn = normalize(v_world_normal);
	vec3 weight = wn * wn;
	weight *= weight;
	weight /= max(dot(weight, vec3(1.0)), 0.0001);
	vec3 uvw = v_world_pos * uv_tiling;

	// Rugged volcanic basalt horizontal stratification, sharp fracture seams, and coarse volcanic grain!
	float strata_h = v_world_pos.y * 1.65 + v_world_pos.x * 0.14 + fbm(v_world_pos.xz * 0.22) * 1.3;
	float strata_band = smoothstep(0.22, 0.78, sin(strata_h * 3.2) * 0.5 + 0.5);
	float strata = fbm(vec2(v_world_pos.x * 0.32 + v_world_pos.z * 0.26, v_world_pos.y * 1.45));
	float rock_grain = low_detail ? 0.5 : fbm(v_world_pos.xz * 2.2 + vec2(v_world_pos.y * 2.8, 1.7));
	float grit = low_detail ? 0.5 : vnoise(v_world_pos.xz * 9.5 + vec2(v_world_pos.y * 11.2, 4.3));
	float v_crack = smoothstep(0.08, 0.38, abs(vnoise(vec2(v_world_pos.x * 1.35 + v_world_pos.z * 0.9, v_world_pos.y * 0.42)) - 0.5) * 2.0);
	float h_crack = smoothstep(0.06, 0.32, abs(vnoise(vec2(v_world_pos.x * 0.45, v_world_pos.y * 2.4 + v_world_pos.z * 0.35)) - 0.5) * 2.0);
	float cracks = v_crack * h_crack;

	vec3 basalt = mix(rock_dark, rock_mid, strata * 0.52 + strata_band * 0.24 + rock_grain * 0.24);
	// Warm mineral iron-brown volcanic streaks on dry rock faces.
	basalt = mix(basalt, basalt * vec3(1.18, 1.04, 0.88), smoothstep(0.55, 0.88, rock_grain) * 0.45);
	basalt *= 0.58 + 0.42 * cracks;
	float ao = 0.58 + 0.42 * cracks;

	float basalt_rough = 0.88 - 0.12 * strata_band;
	if (use_textures) {
		vec4 tex = project_rock(albedo_tex, uvw, weight);
		float patina = smoothstep(0.26, 0.72, fbm(v_world_pos.xy * 0.24 + v_world_pos.z * 0.12));
		tex.rgb *= mix(vec3(0.26, 0.32, 0.34), vec3(1.0, 1.02, 0.84), patina);
		basalt = mix(basalt, tex.rgb, 0.82);
		basalt_rough = mix(basalt_rough, tex.a, 0.85);
		if (use_ao) {
			ao *= project_rock(ao_tex, uvw, weight).r;
		}
		if (!low_detail) {
			NORMAL = mat3(VIEW_MATRIX) * rock_normal(uvw, weight, wn);
		}
	} else if (!low_detail) {
		// Strong multi-scale fractured volcanic stone micro-normal perturbation (crisp stone, never plastic!).
		float relief = (strata_band * 0.022 + strata * 0.018 + rock_grain * 0.014 + grit * 0.005) * (0.35 + 0.65 * cracks);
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

	// World-normal upward moss blending + rich damp cliff moss patches clinging to moist ledges!
	float moss_noise = fbm(v_world_pos.xz * 0.48 + vec2(v_world_pos.y * 0.32, 3.1));
	float moss_detail = low_detail ? 0.5 : vnoise(v_world_pos.xz * 3.8 + vec2(v_world_pos.y * 2.9, 1.2));
	float up_mask = smoothstep(0.32, 0.74, wn.y + (moss_noise - 0.42) * 0.62);
	float damp_patch = smoothstep(0.52, 0.78, moss_noise) * smoothstep(-0.25, 0.40, wn.y) * smoothstep(river_level + 0.9, river_level + 3.2, v_world_pos.y);
	float above_water = smoothstep(river_level - 0.10, river_level + 0.70, v_world_pos.y);
	float moss_mask = clamp(max(up_mask, damp_patch * 0.82) * moss_amount * above_water, 0.0, 1.0);

	vec3 moss_col = mix(moss_rich, moss_bright, smoothstep(0.30, 0.78, moss_detail * 0.55 + moss_noise * 0.45));
	moss_col *= (0.46 + 0.95 * cracks) * (0.60 + 0.8 * grit);
	vec3 col = mix(basalt, moss_col, moss_mask);
	float rough = mix(basalt_rough, 0.92, moss_mask);

	// Wet shoreline darkening near river_level, waterfall spray zone wetting, and rain.
	// Vary wetness by rock crevices so wet stone glistens realistically without turning into smooth rubber!
	float wet_river = 1.0 - smoothstep(river_level - 0.1, river_level + 1.05, v_world_pos.y + (moss_noise - 0.5) * 0.35);
	float dist_plunge = length(v_world_pos.xz - plunge_pos);
	float splash_h = 1.0 - smoothstep(river_level + 2.0, river_level + 15.0, v_world_pos.y);
	float wet_splash = (1.0 - smoothstep(splash_radius * 0.40, splash_radius, dist_plunge)) * splash_h * 0.78;
	float wetness = clamp(max(max(wet_river, wet_splash), rain * 0.82), 0.0, 1.0);

	col *= mix(1.0, mix(0.48, 0.76, moss_mask), wetness);
	float wet_rough = mix(0.30 + 0.24 * (1.0 - cracks) + 0.12 * grit, 0.56, moss_mask);
	rough = mix(rough, wet_rough, wetness);

	// Light reflected from gaps in the canopy reaches exposed rock above the pool.
	vec2 gap_uv = v_world_pos.xy * vec2(0.21, 0.30) + v_world_pos.z * 0.15;
	float gap = smoothstep(0.44, 0.67, fbm(gap_uv) + (rock_grain - 0.5) * 0.27);
	float slope = max(dot(NORMAL, mat3(VIEW_MATRIX) * normalize(vec3(-0.54, 0.72, 0.42))), 0.0);
	float shelter = smoothstep(river_level, 7.0, v_world_pos.y);
	col *= mix(vec3(0.44, 0.59, 0.63), vec3(1.0), shelter);
	vec3 bounce = mix(vec3(0.21, 0.44, 0.72), vec3(2.60, 2.34, 1.66), daylight);
	EMISSION = col * bounce * (gap * slope * (1.0 - 0.86 * cloud));
	ALBEDO = max(col, vec3(0.0));
	AO = clamp(ao, 0.25, 1.0);
	ROUGHNESS = clamp(rough, 0.24, 0.96);
	SPECULAR = mix(0.34, 0.56, wetness * (1.0 - moss_mask * 0.65));
	METALLIC = 0.0;
}
