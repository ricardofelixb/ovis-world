shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

// Craggy alpine granite rock shader for GraniteBoulderA, GraniteBoulderB, and AlpineCliffOutcrop.
// Triplanar PBR blending sharp fractured crystalline alpine granite with crevice hoarfrost & ledge snow.

uniform sampler2D rock_albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D rock_normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D rock_ao_tex : filter_linear_mipmap, repeat_enable;
uniform bool use_rock_textures = false;
uniform bool use_rock_ao = false;
uniform float rock_uv_scale = 0.40;

uniform sampler2D snow_albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D snow_normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform bool use_snow_textures = false;
uniform float snow_uv_scale = 0.45;

uniform float snow_amount = 0.25;
uniform float daylight = 1.0;
uniform float alpenglow = 0.0;
uniform vec3 sun_color : source_color = vec3(1.0, 0.96, 0.90);
uniform vec3 fog_color : source_color = vec3(0.74, 0.82, 0.92);
uniform float lake_level = -2.2;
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
	for (int i = 0; i < 4; i++) {
		v += a * vnoise_grad(p).x;
		p = p * 2.06 + vec2(7.3, 13.1);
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
		p = rot * p * 2.12 + vec2(5.1, 11.7);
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

	// Crisp stratified crystalline alpine granite facets, couloir ridges, fracture seams & mineral quartz!
	vec3 strata_g = vnoise_grad(vec2(v_world_pos.x * 0.72 + v_world_pos.z * 0.58, v_world_pos.y * 2.10));
	vec3 micro_g = low_detail ? vec3(0.5, 0.0, 0.0) : vnoise_grad(v_world_pos.xz * 4.8 + vec2(v_world_pos.y * 5.2, 1.9));
	float ridge_crag = low_detail ? 0.5 : ridged_fbm(vec2(v_world_pos.x * 0.55 + v_world_pos.z * 0.45, v_world_pos.y * 0.85));
	float grain = low_detail ? 0.5 : fbm(v_world_pos.xz * 3.2 + vec2(v_world_pos.y * 3.6, 1.7));
	float v_crack = smoothstep(0.04, 0.28, abs(vnoise_grad(vec2(v_world_pos.x * 1.6 + v_world_pos.z * 1.1, v_world_pos.y * 0.55)).x - 0.5) * 2.0);
	float h_crack = smoothstep(0.04, 0.26, abs(vnoise_grad(vec2(v_world_pos.x * 0.6, v_world_pos.y * 2.6 + v_world_pos.z * 0.5)).x - 0.5) * 2.0);
	float cracks = v_crack * h_crack;

	vec3 granite_dark = vec3(0.062, 0.074, 0.098);
	vec3 granite_mid = vec3(0.19, 0.21, 0.245);
	vec3 granite_quartz = vec3(0.40, 0.43, 0.47);
	vec3 rock = mix(granite_dark, granite_mid, clamp(strata_g.x * 0.34 + grain * 0.34 + ridge_crag * 0.32, 0.0, 1.0));
	rock = mix(rock, granite_quartz, smoothstep(0.62, 0.88, grain * 0.5 + ridge_crag * 0.5) * 0.42);
	rock *= 0.48 + 0.52 * cracks;

	float rock_rough = 0.88 - 0.12 * strata_g.x;
	float ao = (0.52 + 0.48 * cracks) * clamp(v_vcol.r, 0.45, 1.0);
	vec3 world_n = wn;

	if (use_rock_textures) {
		vec3 uvw = v_world_pos * rock_uv_scale;
		vec4 rtex = project_triplanar(rock_albedo_tex, uvw, tw);
		rock = mix(rock, rtex.rgb * 0.88, 0.82);
		rock_rough = mix(rock_rough, clamp(rtex.a, 0.42, 0.96), 0.82);
		if (use_rock_ao) {
			ao *= project_triplanar(rock_ao_tex, uvw, tw).r;
		}
		if (!low_detail) {
			world_n = triplanar_normal(rock_normal_tex, uvw, tw, wn, 0.85);
		}
	} else if (!low_detail) {
		vec3 pert = vec3(
			-(strata_g.y * 0.55 + micro_g.y * 0.35),
			-(strata_g.z * 0.35),
			-(strata_g.y * 0.42 + micro_g.z * 0.35)
		);
		world_n = normalize(wn + pert * (0.55 + 0.45 * cracks));
	}

	// Crisp hoarfrost & blown snow settling on upward rock shelves & fracture crevices!
	float snow_noise = fbm(v_world_pos.xz * 1.1 + vec2(v_world_pos.y * 0.5, 3.1));
	float dust_mask = smoothstep(0.56 - 0.14 * snow_amount, 0.78 - 0.10 * snow_amount, wn.y + (snow_noise - 0.48) * 0.34 + (ridge_crag - 0.5) * 0.18);
	float frost_crevice = (1.0 - cracks) * smoothstep(0.22, 0.70, wn.y) * (0.28 + 0.35 * snow_amount);
	float snow_blend = clamp(max(dust_mask, frost_crevice), 0.0, 1.0);

	vec3 snow_col = mix(vec3(0.58, 0.70, 0.86), vec3(0.92, 0.95, 0.99), daylight);
	if (use_snow_textures) {
		vec4 stex = project_triplanar(snow_albedo_tex, v_world_pos * snow_uv_scale, tw);
		snow_col = mix(snow_col, stex.rgb, 0.68);
	}
	snow_col = mix(snow_col, snow_col * sun_color, alpenglow * 0.38);

	float ice_rim = 1.0 - smoothstep(lake_level - 0.1, lake_level + 0.60, v_world_pos.y + (snow_noise - 0.5) * 0.22);
	vec3 col = mix(rock, snow_col, snow_blend);
	col *= mix(1.0, 0.62, ice_rim * (1.0 - snow_blend * 0.7));

	// Subtle cold blue-violet aerial haze tying distant lake headland cliffs into valley depth.
	float dist = length(v_world_pos.xz);
	float aerial = smoothstep(78.0, 225.0, dist) * (0.28 + 0.18 * snow_amount);
	vec3 aerial_col = mix(mix(fog_color, vec3(0.035, 0.062, 0.135), 0.45), mix(fog_color, vec3(0.56, 0.67, 0.86), 0.38), daylight);
	col = mix(col, aerial_col, aerial);

	float rough = mix(rock_rough, 0.64, snow_blend);
	rough = mix(rough, 0.22, ice_rim * (1.0 - snow_blend * 0.7));

	NORMAL = normalize((VIEW_MATRIX * vec4(world_n, 0.0)).xyz);
	ALBEDO = max(col, vec3(0.0));
	AO = clamp(ao, 0.25, 1.0);
	ROUGHNESS = clamp(rough, 0.16, 0.96);
	SPECULAR = mix(0.36, 0.62, ice_rim);
	METALLIC = 0.0;
}
