shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform bool use_textures = false;

uniform vec3 base_tint : source_color = vec3(0.14, 0.34, 0.10);
uniform vec3 tip_tint : source_color = vec3(0.28, 0.48, 0.13);
uniform vec3 backlight_tint : source_color = vec3(0.36, 0.52, 0.11);
uniform float base_roughness = 0.44;
uniform float sway_strength = 0.16;
uniform float vein_scale = 12.0;

uniform float rain = 0.0;
uniform float cloud = 0.0;
uniform float daylight = 1.0;
uniform float dusk = 0.0;
uniform bool still = false;
uniform bool low_detail = false;

varying vec3 v_world_pos;
varying vec4 v_inst;
varying float v_height;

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
	// Use abs(VERTEX.y) so hanging vines (extending downward from Y=0) sway smoothly at tips while pinned at Y=0.
	v_height = abs(VERTEX.y);
	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);

	// Gentle tropical breeze sway (completely frozen in reduced_motion / still).
	if (!still && sway_strength > 0.001) {
		float wind = 1.0 + 0.65 * rain;
		float phase = wp.x * 0.27 + wp.z * 0.31 + INSTANCE_CUSTOM.x * 6.283185;
		float h_weight = smoothstep(0.25, 3.2, v_height) * (0.35 + 0.65 * clamp(UV.y, 0.0, 1.0));
		float primary = sin(TIME * 1.15 + phase);
		float flutter = sin(TIME * 2.95 + wp.x * 1.3 + wp.y * 1.1) * 0.24;
		float amp = sway_strength * wind * h_weight;
		VERTEX.x += (primary + flutter) * amp;
		VERTEX.z += (cos(TIME * 0.92 + phase * 1.1) + flutter * 0.7) * amp * 0.72;
		VERTEX.y -= abs(primary) * amp * 0.14;
		wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	}
	v_world_pos = wp.xyz;
}

// The large blades high in the tree mesh carry pairs of smaller leaflets.
// Their inclined axes meet the stem. Keep the stem and terminal leaf intact.
float leaflet(vec2 uv) {
	float across = abs(uv.x - 0.5) * 2.0;
	float row = (uv.y - 0.19 * across) * 5.0 + step(0.5, uv.x) * 0.21;
	float width = sin(PI * clamp(across, 0.0, 1.0));
	float side = 0.44 * sqrt(max(0.0, width)) - abs(fract(row) - 0.5);
	float tip = 0.39 - length(vec2(across, (uv.y - 0.84) * 2.7));
	return max(0.045 - across, max(tip, side));
}

void fragment() {
	// Per-instance natural botanical variation (emerald <-> warm olive <-> deep shade green).
	float hue_var = (v_inst.x > 0.001 || v_inst.y > 0.001) ? v_inst.x : 0.5;
	float val_var = (v_inst.y > 0.001) ? (0.56 + 0.62 * v_inst.y) : 1.0;

	vec3 col = mix(base_tint, tip_tint, smoothstep(0.15, 0.95, clamp(UV.y, 0.0, 1.0)));
	col *= mix(vec3(0.48, 0.85, 1.27), vec3(1.35, 1.07, 0.69), hue_var);
	col *= val_var;

	if (use_textures) {
		vec4 tex = texture(albedo_tex, UV);
		col *= mix(vec3(1.0), tex.rgb * 1.65, 0.65);
		if (!low_detail) {
			NORMAL_MAP = vec3(texture(normal_tex, UV).rg, 1.0);
			NORMAL_MAP_DEPTH = 0.65;
		}
	}

	// Procedural midrib + angled lateral botanical veins & organic pigment mottling.
	float dist_mid = abs(UV.x - 0.5) * 2.0;
	float midrib = vein_line(UV.x - 0.5, 0.022 * (1.15 - 0.55 * clamp(UV.y, 0.0, 1.0)));
	float lat_coord = UV.y * vein_scale - dist_mid * 0.65;
	float lateral = low_detail ? 0.0 : vein_line(fract(lat_coord) - 0.5, 0.035) * (1.0 - 0.65 * dist_mid);
	float mottle = low_detail ? 0.5 : vnoise(UV * vec2(5.5, 7.5) + v_world_pos.xz * 0.35);

	// Broad patches of transmitted light separated by dense canopy shade.
	float canopy = vnoise(v_world_pos.xz * 0.38 + v_world_pos.y * vec2(0.13, -0.19));
	float opening = smoothstep(0.33, 0.79, canopy + 0.16 * (mottle - 0.5));
	float light = mix(0.20, 1.1, opening);
	float rib = sin(lat_coord * TAU + 1.8 * mottle);
	float detail = 1.0 - smoothstep(0.1, 0.5, fwidth(lat_coord));
	col *= 1.0 + (rib * 0.075 + 0.08 * sin(lat_coord * TAU * 4.0)) * detail;
	col *= mix(vec3(0.72, 0.84, 0.91), vec3(1.06, 1.0, 0.78), opening);
	col *= 0.61 + 0.53 * mottle;
	// Bright yellow-green midrib & lateral veins catch warm tropical sun.
	col += vec3(0.034, 0.063, 0.012) * (midrib * 0.95 + lateral * 0.45);
	// Slightly lighter, softer matte underside when viewed from below (!FRONT_FACING).
	if (!FRONT_FACING) {
		col = mix(col, col * vec3(1.14, 1.18, 0.92), 0.32);
	}

	// Glossy tropical rain wetness: deeper saturated green, low roughness, higher specular.
	float wet = clamp(rain, 0.0, 1.0);
	col *= mix(1.0, 0.78, wet);
	float rough = mix(base_roughness + 0.14 * mottle, 0.14 + 0.06 * mottle, wet);
	if (!FRONT_FACING) {
		rough = mix(rough, min(0.82, rough + 0.18), 0.6);
	}

	// Subsurface BACKLIGHT translucency: sunlit warm emerald-gold glow through tropical blades!
	float thin = 0.55 + 0.45 * dist_mid * (0.4 + 0.6 * clamp(UV.y, 0.0, 1.0));
	vec3 warm_sun = mix(backlight_tint, backlight_tint * vec3(1.25, 0.92, 0.65), dusk * 0.6);
	vec3 sss = warm_sun * thin * (0.15 + 0.85 * daylight) * (1.0 - 0.35 * wet);

	if (v_inst.z > 0.5 && !low_detail) {
		if (leaflet(UV) < 0.0) {
			discard;
		}
		float variation = vnoise(v_world_pos.xz * 6.0 + v_world_pos.y);
		col *= mix(vec3(0.34, 0.60, 0.74), vec3(1.24, 1.19, 0.90), variation);
	}
	float haze = smoothstep(26.0, 73.0, length(VERTEX)) * daylight;
	// Match the direct light attenuation in Selva's atmosphere.
	float sunlit = opening * daylight * (1.0 - 0.84 * cloud) * (1.0 - wet);
	EMISSION = vec3(0.099, 0.19, 0.18) * haze + col * sunlit * 0.48;
	ALBEDO = max(col * light * (1.0 - haze * 0.55), vec3(0.0));
	BACKLIGHT = max(sss * light * 0.54, vec3(0.0));
	ROUGHNESS = clamp(rough, 0.10, 0.92);
	SPECULAR = mix(0.18, 0.49, wet) * light;
	METALLIC = 0.0;
}
