shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled, blend_mix;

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

varying vec3 world_pos;
varying vec3 world_normal;
varying vec4 v_color;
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
	clock = still ? 0.0 : TIME;
	v_color = COLOR;
	vec3 pos = VERTEX;
	if (!still) {
		float speed = 2.4 + COLOR.r * 1.4;
		float billow = sin(UV.y * 12.0 - clock * speed * 2.2 + UV.x * 9.0) * 0.045;
		pos += NORMAL * billow * (0.35 + 0.65 * UV.y);
	}
	world_pos = (MODEL_MATRIX * vec4(pos, 1.0)).xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	VERTEX = pos;
}

void fragment() {
	float tier_speed = 1.85 + v_color.r * 0.95 + rain * 0.45;
	float ledge_boost = v_color.g;
	float boil_flag = v_color.b;

	// Layered falling whitewater streaks.
	float u = UV.x;
	float v = UV.y;
	float s1 = noise(vec2(u * 9.0, v * 3.8 - clock * tier_speed));
	float s2 = low_detail ? 0.5 : noise(vec2(u * 20.0 + s1 * 0.9, v * 7.6 - clock * tier_speed * 1.42));
	float s3 = noise(vec2(u * 5.0 - 1.7, v * 2.2 - clock * tier_speed * 0.78));

	float edge_fade = smoothstep(0.0, 0.14, u) * smoothstep(1.0, 0.86, u);
	float crest_foam = exp(-v * 7.0) * 0.85;
	float impact_foam = smoothstep(0.76, 1.0, v) * (0.78 + 0.35 * ledge_boost);
	float streaks = smoothstep(0.28, 0.82, s1 * 0.55 + s2 * 0.45);
	float core_ribbon = smoothstep(0.18, 0.72, s3 * 0.6 + s1 * 0.4);

	float foam = clamp(streaks * 0.82 + crest_foam + impact_foam + boil_flag * 0.45, 0.0, 1.0);
	float alpha = clamp((0.36 + 0.56 * core_ribbon + 0.45 * foam) * edge_fade, 0.0, 0.96);
	if (boil_flag > 0.5) {
		// Plunge boil collar fades smoothly radially.
		float radial = smoothstep(0.0, 0.25, v) * smoothstep(1.0, 0.45, v);
		alpha = clamp((0.45 + 0.55 * streaks) * edge_fade * radial, 0.0, 0.92);
	}

	float direct_vis = 1.0 - max(cloud, rain) * 0.72;
	vec3 water_core = mix(vec3(0.09, 0.22, 0.28), vec3(0.24, 0.58, 0.62), daylight_u);
	vec3 spray = mix(vec3(0.32, 0.44, 0.56), vec3(0.92, 0.97, 0.99), daylight_u);
	spray += vec3(0.34, 0.15, 0.06) * dusk_u;
	spray *= (0.78 + 0.22 * direct_vis);

	vec3 col = mix(water_core, spray, foam);
	// Soft luminous moonlight / sunlight rim on the aerated cascades.
	vec3 n = normalize(world_normal);
	vec3 view_dir = normalize(CAMERA_POSITION_WORLD - world_pos);
	float rim = pow(1.0 - clamp(abs(dot(n, view_dir)), 0.0, 1.0), 2.5);
	col += spray * rim * (dim ? 0.14 : 0.28);

	float dist = length(world_pos - CAMERA_POSITION_WORLD);
	vec3 haze = mix(vec3(0.055, 0.10, 0.165), vec3(0.60, 0.76, 0.82), daylight_u);
	haze = mix(haze, vec3(0.32, 0.38, 0.44) * (0.35 + daylight_u * 1.15), max(cloud, rain) * 0.72);
	haze += vec3(0.48, 0.18, 0.06) * dusk_u;
	float veil = clamp(1.0 - exp(-max(0.0, dist - 18.0) * (0.0045 + rain * 0.004)), 0.0, 0.72);
	col = mix(col, haze, veil);

	ALBEDO = pow(max(col, vec3(0.0)), vec3(2.2));
	ALPHA = alpha;
}
