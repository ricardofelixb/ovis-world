shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Static (non-TIME) twin of pine_foliage.gdshader for sheltered indoor IndoorSpruce planters.
// Omitting TIME in vertex() lets Forward+ cache static interior shadow maps instead of
// re-rendering shadow-casting cabin lights every frame.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform bool use_textures = false;

uniform vec3 base_tint : source_color = vec3(0.068, 0.165, 0.082);
uniform vec3 tip_tint : source_color = vec3(0.155, 0.295, 0.135);
uniform vec3 backlight_tint : source_color = vec3(0.22, 0.40, 0.16);
uniform float base_roughness = 0.48;
uniform float needle_density = 26.0;

uniform float daylight = 1.0;
uniform float alpenglow = 0.0;
uniform vec3 sun_color : source_color = vec3(1.0, 0.96, 0.90);
uniform bool low_detail = false;

varying vec3 v_world_pos;
varying vec4 v_inst;
varying vec4 v_vcol;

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

void vertex() {
	v_inst = INSTANCE_CUSTOM;
	v_vcol = COLOR;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float across = abs(UV.x - 0.5) * 2.0;
	float along = clamp(UV.y, 0.0, 1.0);

	float asym = step(0.5, UV.x) * 0.37;
	float shoot_t = fract(along * 5.2 + asym);
	float shoot_lobe = sin(PI * pow(max(clamp(shoot_t, 0.0, 1.0), 1e-6), 0.62));
	float chevron = along * needle_density - across * 4.2 + asym * 1.8;
	float needle_wave = 0.5 + 0.5 * sin(chevron * TAU);
	if (!low_detail) {
		float taper = 1.0 - smoothstep(0.75, 1.0, along) * 0.48;
		float fringe_limit = (0.30 + 0.48 * shoot_lobe + 0.22 * needle_wave) * taper;
		if (across > fringe_limit) {
			discard;
		}
	}

	float hue_var = (v_inst.x > 0.001 || v_inst.y > 0.001) ? v_inst.x : 0.5;
	float val_var = (v_inst.y > 0.001) ? (0.84 + 0.30 * v_inst.y) : 1.0;

	vec3 col = mix(base_tint, tip_tint, smoothstep(0.12, 0.94, along));
	col *= mix(vec3(0.90, 0.98, 1.06), vec3(1.10, 1.04, 0.90), hue_var);
	col *= val_var;

	if (use_textures) {
		vec4 tex = texture(albedo_tex, UV);
		col *= mix(vec3(1.0), tex.rgb * 1.55, 0.55);
		if (!low_detail) {
			NORMAL_MAP = vec3(texture(normal_tex, UV).rg, 1.0);
			NORMAL_MAP_DEPTH = 0.60;
		}
	}

	float mottle = low_detail ? 0.5 : vnoise(UV * vec2(7.0, 14.0) + v_world_pos.xz * 0.4);
	float twig_spine = 1.0 - smoothstep(0.02, 0.10, across);
	col = mix(col, vec3(0.16, 0.11, 0.08), twig_spine * (1.0 - along * 0.65) * 0.50);
	col *= 0.80 + 0.28 * needle_wave * (0.65 + 0.35 * mottle);

	float inner_ao = clamp(v_vcol.r, 0.24, 1.0);
	col *= mix(0.48, 1.08, inner_ao);

	float thin = 0.42 + 0.58 * across * (0.4 + 0.6 * along);
	vec3 warm_sss = mix(backlight_tint, backlight_tint * sun_color * 1.15, alpenglow * 0.5);
	vec3 sss = warm_sss * thin * (0.20 + 0.80 * daylight) * inner_ao;

	ALBEDO = max(col, vec3(0.0));
	BACKLIGHT = max(sss * 0.45, vec3(0.0));
	AO = clamp(inner_ao, 0.28, 1.0);
	ROUGHNESS = clamp(base_roughness + 0.12 * mottle, 0.24, 0.90);
	SPECULAR = 0.34 * inner_ao;
	METALLIC = 0.0;
}
