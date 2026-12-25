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

varying vec3 world_pos;
varying vec4 v_color;
varying vec2 flow_uv;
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

// Concentric expanding raindrop rings across a tiled world grid.
vec2 rain_ripples(vec2 p, float t, float amount) {
	vec2 grad = vec2(0.0);
	if (amount <= 0.01) {
		return grad;
	}
	int layers = low_detail ? 1 : 2;
	for (int l = 0; l < layers; l++) {
		float scale = l == 0 ? 1.15 : 2.05;
		vec2 q = p * scale + vec2(float(l) * 19.3, float(l) * 7.1);
		vec2 cell = floor(q);
		vec2 f = fract(q) - 0.5;
		float h = hash(cell + float(l) * 31.7);
		vec2 center = (vec2(h, fract(h * 17.3)) - 0.5) * 0.55;
		vec2 delta = f - center;
		float d = length(delta);
		float phase = fract(t * (1.25 + 0.45 * fract(h * 9.1)) + h * 6.2831);
		float radius = phase * 0.46;
		float dr = (d - radius) * 28.0;
		float ring = exp(-dr * dr) * sin((d - radius) * 44.0);
		float fade = (1.0 - phase) * smoothstep(0.0, 0.08, phase) * step(1.0 - amount * 0.85, fract(h * 5.7));
		grad += (delta / max(d, 1e-4)) * ring * fade * (l == 0 ? 0.14 : 0.09);
	}
	return grad * amount;
}

vec3 sample_sky(vec3 ray, vec3 key_dir) {
	float h = max(0.0, ray.y);
	float clear = 1.0 - cloud;
	float twilight = (1.0 - smoothstep(0.075, 0.36, abs(light_dir_u.y))) * clear;
	float toward = max(0.0, dot(ray, key_dir));
	vec3 top = mix(vec3(0.012, 0.028, 0.068), vec3(0.11, 0.34, 0.68), daylight_u);
	vec3 rim = mix(vec3(0.036, 0.078, 0.145), vec3(0.68, 0.86, 0.96), daylight_u);
	rim = mix(rim, vec3(0.20, 0.26, 0.32) * (0.38 + daylight_u * 1.4), cloud);
	rim = mix(rim, vec3(1.55, 0.52, 0.18) * (0.45 + toward * 0.7), twilight);
	vec3 sky = mix(top, rim, exp(-4.8 * h));
	sky += clear * pow(toward, 18.0) * mix(vec3(0.95, 0.48, 0.22), vec3(1.0, 0.94, 0.82), daylight_u) * daylight_u;
	// Reflected green jungle canopy wall near low angles.
	float canopy_band = smoothstep(0.32, 0.02, h);
	vec3 canopy_ref = mix(vec3(0.018, 0.048, 0.036), vec3(0.085, 0.21, 0.095), daylight_u) * (0.85 + 0.35 * noise(ray.xz * 6.0));
	sky = mix(sky, canopy_ref, canopy_band * 0.52);
	return sky;
}

void vertex() {
	clock = still ? 0.0 : TIME;
	v_color = COLOR;
	flow_uv = UV;
	vec3 pos = VERTEX;
	if (!still) {
		float chop = sin(UV.y * 1.15 - clock * 2.4 + UV.x * 7.0) * 0.028;
		chop += cos(UV.y * 2.1 - clock * 3.3 - UV.x * 11.0) * 0.014;
		pos.y += chop * (0.55 + COLOR.r * 1.35 + rain * 0.45);
	}
	vec4 wp = MODEL_MATRIX * vec4(pos, 1.0);
	world_pos = wp.xyz;
	VERTEX = pos;
}

void fragment() {
	vec3 view_dir = normalize(CAMERA_POSITION_WORLD - world_pos);
	float dist = length(world_pos - CAMERA_POSITION_WORLD);

	bool night_mode = light_dir_u.y < 0.02;
	vec3 key_dir = normalize(night_mode ? vec3(-light_dir_u.x, max(0.30, -light_dir_u.y), -light_dir_u.z) : light_dir_u);
	float direct_vis = 1.0 - max(cloud, rain) * 0.78;

	float plunge = v_color.r;
	float boulder_prox = v_color.g;
	float shallow = v_color.b;

	// Dual-octave animated downstream flow field.
	vec2 f1 = vec2(flow_uv.x * 5.5, flow_uv.y * 0.36 - clock * 0.62);
	vec2 f2 = vec2(flow_uv.x * 11.0 + 3.1, flow_uv.y * 0.72 - clock * 0.98);
	float w1 = noise(f1);
	float w2 = low_detail ? 0.5 : noise(f2 + vec2(w1 * 0.7, -w1 * 0.4));
	float w3 = noise(vec2(flow_uv.x * 8.5 - w1 * 0.5, flow_uv.y * 0.52 - clock * 1.15));

	// Perturbed water surface normal from downstream ripples + raindrop rings.
	vec2 slope = vec2((w1 - 0.5) * 0.14 + (w2 - 0.5) * 0.11, (w3 - 0.5) * 0.16);
	slope *= (1.0 + plunge * 1.2 + boulder_prox * 0.8);
	vec2 drop_grad = rain_ripples(world_pos.xz, clock, rain);
	slope += drop_grad * 1.4;
	vec3 n = normalize(vec3(slope.x, 1.0, slope.y));

	// Fresnel reflection.
	float ndv = clamp(dot(n, view_dir), 0.0, 1.0);
	float fresnel = 0.05 + 0.95 * pow(1.0 - ndv, 4.4);
	vec3 refl_ray = reflect(-view_dir, n);
	vec3 sky_refl = sample_sky(refl_ray, key_dir);

	// Rich tropical river water body: amber-moss shallows -> deep jade-emerald -> aerated plunge turquoise.
	vec3 deep_water = mix(vec3(0.015, 0.048, 0.058), vec3(0.045, 0.195, 0.185), daylight_u);
	vec3 shallow_water = mix(vec3(0.032, 0.068, 0.048), vec3(0.13, 0.25, 0.15), daylight_u);
	vec3 plunge_tint = mix(vec3(0.055, 0.135, 0.155), vec3(0.18, 0.46, 0.44), daylight_u);
	vec3 body = mix(deep_water, shallow_water, shallow * 0.85);
	body = mix(body, plunge_tint, plunge * 0.72);
	body *= (0.86 + 0.28 * w1);

	vec3 col = mix(body, sky_refl, clamp(fresnel * 0.88 + 0.10, 0.0, 0.92));

	// Sun or moonlight water sparkle.
	vec3 hv = key_dir + view_dir;
	vec3 half_v = hv / max(length(hv), 1e-4);
	float glint = pow(max(0.0, dot(n, half_v)), 140.0) * (dim ? 0.28 : 1.15) * direct_vis;
	vec3 glint_col = mix(vec3(0.65, 0.80, 1.0), vec3(1.15, 0.95, 0.72), daylight_u);
	col += glint_col * glint;

	// Warm pavilion lantern reflections dancing on the ripples at dusk and night.
	float night_amt = 1.0 - smoothstep(0.10, 0.68, daylight_u);
	if (night_amt > 0.01) {
		vec2 to_pav = max(abs(world_pos.xz - vec2(-6.0, 0.0)) - vec2(22.0, 9.0), vec2(0.0));
		float pav_d = length(to_pav);
		float rip = noise(vec2(world_pos.x * 1.8 + slope.x * 9.0, world_pos.z * 0.55 - clock * 0.7));
		float shimmer = pow(smoothstep(0.38, 0.94, rip), 1.8);
		float lantern_band = exp(-pav_d * 0.12) * (0.20 + 0.80 * shimmer) * (0.35 + 0.65 * fresnel);
		col += vec3(1.10, 0.60, 0.22) * lantern_band * night_amt * 0.58;
	}

	// Expanding raindrop ring brightness accent.
	if (rain > 0.01) {
		float ring_bright = length(drop_grad) * (0.28 + 0.55 * daylight_u);
		col += mix(vec3(0.18, 0.26, 0.34), vec3(0.68, 0.78, 0.84), daylight_u) * ring_bright;
	}

	// Whitewater foam: crisp turbulent plunge boil, boulder wakes, and shoreline lace.
	float foam_fine = noise(vec2(flow_uv.x * 18.0 + w1 * 1.4, flow_uv.y * 1.35 - clock * 1.55));
	float foam_noise = 0.52 * foam_fine + 0.30 * w2 + 0.18 * w3;
	float plunge_foam = smoothstep(0.34, 0.82, plunge * (0.58 + 0.78 * foam_noise));
	float boulder_foam = smoothstep(0.42, 0.84, boulder_prox * (0.52 + 0.82 * foam_noise));
	float edge_foam = smoothstep(0.68, 0.96, shallow * (0.58 + 0.62 * foam_noise)) * 0.52;
	float current_streaks = smoothstep(0.78, 0.94, foam_fine * (1.0 - shallow * 0.6)) * (0.14 + 0.24 * plunge);
	float foam = clamp(max(max(plunge_foam, boulder_foam), max(edge_foam, current_streaks)), 0.0, 1.0);

	vec3 foam_col = mix(vec3(0.24, 0.34, 0.44), vec3(0.86, 0.93, 0.95), daylight_u);
	foam_col += vec3(0.28, 0.13, 0.05) * dusk_u;
	foam_col *= (0.76 + 0.24 * direct_vis);
	col = mix(col, foam_col, foam * 0.90);

	// Valley mist aerial perspective.
	vec3 haze = mix(vec3(0.055, 0.10, 0.165), vec3(0.60, 0.76, 0.82), daylight_u);
	haze = mix(haze, vec3(0.32, 0.38, 0.44) * (0.35 + daylight_u * 1.15), max(cloud, rain) * 0.72);
	haze += vec3(0.48, 0.18, 0.06) * dusk_u;
	float veil = clamp(1.0 - exp(-max(0.0, dist - 14.0) * (0.0052 + rain * 0.0045)), 0.0, 0.86);
	col = mix(col, haze, veil);

	ALBEDO = pow(max(col, vec3(0.0)), vec3(2.2));
}
