shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Static variant of foliage.gdshader for sheltered indoor planter foliage.
// Omitting TIME in vertex() lets Forward+ cache static interior shadow maps
// instead of re-rendering every shadow-casting pavilion light each frame.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform bool use_textures = false;

uniform vec3 base_tint : source_color = vec3(0.14, 0.34, 0.10);
uniform vec3 tip_tint : source_color = vec3(0.28, 0.48, 0.13);
uniform vec3 backlight_tint : source_color = vec3(0.36, 0.52, 0.11);
uniform float base_roughness = 0.44;
uniform float vein_scale = 12.0;

uniform float rain = 0.0;
uniform float daylight = 1.0;
uniform float dusk = 0.0;
uniform bool low_detail = false;

varying vec3 v_world_pos;
varying vec4 v_inst;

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

float vein_line(float d, float w) {
	float fw = max(0.0005, 0.75 * fwidth(d));
	return 1.0 - smoothstep(w - fw, w + fw, abs(d));
}

void vertex() {
	v_inst = INSTANCE_CUSTOM;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float hue_var = (v_inst.x > 0.001 || v_inst.y > 0.001) ? v_inst.x : 0.5;
	float val_var = (v_inst.y > 0.001) ? (0.82 + 0.34 * v_inst.y) : 1.0;

	vec3 col = mix(base_tint, tip_tint, smoothstep(0.15, 0.95, clamp(UV.y, 0.0, 1.0)));
	col = mix(col, col * vec3(1.16, 1.08, 0.76), (hue_var - 0.5) * 0.42);
	col *= val_var;

	if (use_textures) {
		vec4 tex = texture(albedo_tex, UV);
		col *= mix(vec3(1.0), tex.rgb * 1.65, 0.65);
		if (!low_detail) {
			NORMAL_MAP = vec3(texture(normal_tex, UV).rg, 1.0);
			NORMAL_MAP_DEPTH = 0.65;
		}
	}

	float dist_mid = abs(UV.x - 0.5) * 2.0;
	float midrib = vein_line(UV.x - 0.5, 0.022 * (1.15 - 0.55 * clamp(UV.y, 0.0, 1.0)));
	float lat_coord = UV.y * vein_scale - dist_mid * 0.65;
	float lateral = low_detail ? 0.0 : vein_line(fract(lat_coord) - 0.5, 0.035) * (1.0 - 0.65 * dist_mid);
	float mottle = low_detail ? 0.5 : vnoise(UV * vec2(5.5, 7.5) + v_world_pos.xz * 0.35);

	col *= 0.86 + 0.24 * mottle;
	col += vec3(0.08, 0.12, 0.02) * (midrib * 0.95 + lateral * 0.45);
	if (!FRONT_FACING) {
		col = mix(col, col * vec3(1.14, 1.18, 0.92), 0.32);
	}

	float wet = clamp(rain, 0.0, 1.0);
	col *= mix(1.0, 0.78, wet);
	float rough = mix(base_roughness + 0.14 * mottle, 0.14 + 0.06 * mottle, wet);
	if (!FRONT_FACING) {
		rough = mix(rough, min(0.82, rough + 0.18), 0.6);
	}

	float thin = 0.55 + 0.45 * dist_mid * (0.4 + 0.6 * clamp(UV.y, 0.0, 1.0));
	vec3 warm_sun = mix(backlight_tint, backlight_tint * vec3(1.25, 0.92, 0.65), dusk * 0.6);
	vec3 sss = warm_sun * thin * (0.15 + 0.85 * daylight) * (1.0 - 0.35 * wet);

	ALBEDO = max(col, vec3(0.0));
	BACKLIGHT = max(sss, vec3(0.0));
	ROUGHNESS = clamp(rough, 0.10, 0.92);
	SPECULAR = mix(0.44, 0.74, wet);
	METALLIC = 0.0;
}
