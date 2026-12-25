shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_linear_mipmap, repeat_disable;

uniform float hour = 11.0;
uniform float rain = 0.0;
uniform float daylight = 1.0;
uniform float dusk = 0.0;
uniform float cloud = 0.0;
uniform bool still = false;
uniform bool low_detail = false;
uniform vec3 sun_direction = vec3(0.35, 0.72, -0.55);
uniform float river_level = -2.2;
uniform vec2 plunge_pos = vec2(0.2, -26.5);
uniform float plunge_radius = 6.2;

varying vec3 v_world_pos;
varying float v_bank_depth;

float hash21(vec2 p) {
	vec3 q = fract(p.xyx * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

vec2 hash22(vec2 p) {
	vec3 q = fract(p.xyx * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.xx + q.yz) * q.zy);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = smoothstep(vec2(0.0), vec2(1.0), fract(p));
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p = rot * p * 2.04 + vec2(13.7, 7.1);
		a *= 0.5;
	}
	return v;
}

// NaN-safe expanding raindrop rings using squared distance guard.
vec2 rain_ripples(vec2 wp, float t, float amount) {
	if (amount <= 0.005 || low_detail) {
		return vec2(0.0);
	}
	vec2 grad = vec2(0.0);
	for (int layer = 0; layer < 2; layer++) {
		float scale = (layer == 0) ? 1.85 : 2.95;
		vec2 p = wp * scale + vec2(float(layer) * 19.3, float(layer) * 7.7);
		vec2 cell = floor(p);
		vec2 f = fract(p);
		for (int dy = -1; dy <= 1; dy++) {
			for (int dx = -1; dx <= 1; dx++) {
				vec2 nb = vec2(float(dx), float(dy));
				vec2 rnd = hash22(cell + nb);
				float cycle = fract(t * (0.85 + 0.45 * rnd.x) + rnd.y);
				vec2 center = nb + 0.18 + 0.64 * rnd;
				vec2 diff = f - center;
				float d2 = dot(diff, diff);
				float dist = sqrt(max(d2, 1e-6));
				float radius = cycle * 0.48;
				float dr = dist - radius;
				float env = exp(-dr * dr * 320.0) * (1.0 - cycle) * smoothstep(0.0, 0.08, cycle);
				float wave_deriv = cos(dr * 78.0) * env;
				grad += (diff / dist) * wave_deriv * (0.085 * amount);
			}
		}
	}
	return grad;
}

float wave_height(vec2 wp, float t) {
	// Gentle flow downstream (+X, slight +Z bend east of plunge pool).
	vec2 flow = vec2(0.45, 0.14) * t;
	float h = 0.0;
	h += 0.50 * vnoise(wp * 0.52 - flow * 0.72);
	h += 0.30 * vnoise(wp * 1.18 + vec2(-flow.x * 1.15, flow.y * 0.85));
	h += 0.20 * vnoise(wp * 2.65 - vec2(flow.x * 1.75, -flow.y * 1.35));

	// Concentric ripples radiating outward from the waterfall plunge pool.
	vec2 dp = wp - plunge_pos;
	float pdist = sqrt(max(dot(dp, dp), 1e-4));
	float p_ring = sin(pdist * 3.8 - t * 4.4) * exp(-pdist * 0.12);
	h += 0.28 * p_ring;
	return h;
}

void vertex() {
	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	v_world_pos = wp.xyz;
	// Encode fallback water depth from vertex color red channel (populated by jungle.gd).
	v_bank_depth = max(0.18, COLOR.r * 5.0);
	float t = still ? 0.0 : TIME;
	float gentle = (sin(wp.x * 0.65 - t * 1.4) + cos(wp.z * 0.75 - t * 1.1)) * 0.018;
	VERTEX.y += gentle;
	v_world_pos.y += gentle;
}

void fragment() {
	float t = still ? 0.0 : TIME;
	vec2 wp = v_world_pos.xz;

	// Analytical normal perturbation from scrolling multi-octave water ripples + rain rings.
	float eps = low_detail ? 0.18 : 0.09;
	float h0 = wave_height(wp, t);
	float hx = wave_height(wp + vec2(eps, 0.0), t);
	float hz = wave_height(wp + vec2(0.0, eps), t);
	vec2 wave_grad = vec2(hx - h0, hz - h0) / eps;
	vec2 rain_grad = rain_ripples(wp, t, rain);
	vec2 total_grad = wave_grad * (0.14 + 0.08 * rain) + rain_grad;

	vec3 world_n = normalize(vec3(-total_grad.x, 1.0, -total_grad.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(world_n, 0.0)).xyz);

	// Reconstruct true water column thickness from depth buffer with safe fallback.
	float raw_depth = texture(depth_tex, SCREEN_UV).x;
	float thickness = v_bank_depth;
	bool valid_depth = raw_depth > 0.0001 && raw_depth < 0.9999;
	if (valid_depth) {
		vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, raw_depth);
		vec4 view_pos = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
		float inv_w = 1.0 / (abs(view_pos.w) > 1e-5 ? view_pos.w : 1.0);
		float scene_z = -(view_pos.z * inv_w);
		float water_z = -VERTEX.z;
		float delta = scene_z - water_z;
		if (delta > -0.05 && delta < 40.0) {
			thickness = max(0.0, delta);
		}
	}

	// Refracted screen sample guarded against sampling foreground above-water objects.
	vec2 refr_offset = total_grad * (0.032 * clamp(thickness * 0.65, 0.0, 1.0));
	vec2 refr_uv = clamp(SCREEN_UV + refr_offset, vec2(0.002), vec2(0.998));
	if (valid_depth && !low_detail) {
		float refr_raw = texture(depth_tex, refr_uv).x;
		vec3 r_ndc = vec3(refr_uv * 2.0 - 1.0, refr_raw);
		vec4 r_view = INV_PROJECTION_MATRIX * vec4(r_ndc, 1.0);
		float r_inv_w = 1.0 / (abs(r_view.w) > 1e-5 ? r_view.w : 1.0);
		float r_scene_z = -(r_view.z * r_inv_w);
		if (r_scene_z < -VERTEX.z) {
			refr_uv = SCREEN_UV;
		}
	}
	vec3 refracted = texture(screen_tex, refr_uv).rgb;

	// Beer-Lambert deep tropical emerald-turquoise depth absorption (matching shaded jungle gorge).
	// Red attenuates rapidly; emerald-teal transmits cleanly through clear shallow water!
	vec3 sigma = vec3(0.95, 0.34, 0.42);
	vec3 transmit = exp(-thickness * sigma);

	vec3 day_shallow = vec3(0.055, 0.19, 0.155);
	vec3 day_deep = vec3(0.015, 0.088, 0.082);
	vec3 dusk_deep = vec3(0.035, 0.082, 0.088);
	vec3 night_deep = vec3(0.008, 0.025, 0.035);
	vec3 water_scatter = mix(night_deep, mix(day_deep, dusk_deep, dusk * 0.65), daylight);
	water_scatter = mix(water_scatter, day_shallow * (0.16 + 0.84 * daylight), exp(-thickness * 0.85) * 0.48);

	// Subsurface caustic glints on shallow submerged stones in sunlight.
	float caust = 0.0;
	if (!low_detail && daylight > 0.15) {
		float c1 = vnoise(wp * 2.3 + vec2(t * 0.35, -t * 0.22));
		float c2 = vnoise(wp * 2.6 - vec2(t * 0.28, t * 0.31));
		caust = pow(clamp(1.0 - abs(c1 - c2) * 3.4, 0.0, 1.0), 3.0);
		caust *= exp(-thickness * 0.95) * daylight * (1.0 - 0.7 * cloud);
	}

	vec3 under_col = refracted * transmit + water_scatter * (1.0 - transmit) + vec3(0.09, 0.19, 0.15) * caust * 0.42;

	// Schlick Fresnel reflection: shaded emerald canopy overhead + subtle sky highlight at grazing angles.
	float ndotv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fresnel = 0.02 + 0.98 * pow(1.0 - ndotv, 4.5);
	vec3 canopy_refl = vec3(0.045, 0.105, 0.075);
	vec3 sky_day = mix(canopy_refl, vec3(0.20, 0.36, 0.35), smoothstep(0.15, 0.85, 1.0 - ndotv));
	vec3 sky_dusk = vec3(0.38, 0.24, 0.18);
	vec3 sky_night = vec3(0.02, 0.04, 0.07);
	vec3 refl_tint = mix(sky_night, mix(sky_day, sky_dusk, dusk * 0.65), daylight);
	refl_tint = mix(refl_tint, refl_tint * 0.72, cloud * 0.55);

	vec3 color = mix(under_col, refl_tint, clamp(fresnel * 0.44, 0.0, 0.52));

	// Crisp rock shoreline foam & churning waterfall plunge-pool whitewater!
	float foam_noise = fbm(wp * 1.45 - vec2(t * 0.38, t * 0.12));
	float shore_foam = (1.0 - smoothstep(0.02, 0.28, thickness)) * smoothstep(0.44, 0.78, foam_noise);

	vec2 dp = wp - plunge_pos;
	float pdist = sqrt(max(dot(dp, dp), 1e-4));
	float p_radial = 1.0 - smoothstep(plunge_radius * 0.16, plunge_radius * 0.95, pdist);
	float boil_noise = fbm(wp * 1.95 - (dp / pdist) * (t * 1.25));
	float plunge_falloff = 1.0 - smoothstep(plunge_radius * 0.22, plunge_radius * 1.05, pdist);
	float plunge_foam = smoothstep(0.28, 0.72, p_radial * 1.18 + (boil_noise - 0.44) * 0.72) * plunge_falloff;

	// Secondary side-stream splash ring (west of main plunge).
	vec2 dp_side = wp - (plunge_pos + vec2(-4.9, -0.4));
	float sdist = sqrt(max(dot(dp_side, dp_side), 1e-4));
	float side_falloff = 1.0 - smoothstep(0.5, 2.8, sdist);
	float side_foam = smoothstep(0.36, 0.74, (1.0 - smoothstep(0.3, 2.5, sdist)) * 1.08 + (boil_noise - 0.45) * 0.6) * side_falloff;

	float total_foam = clamp(max(shore_foam * 0.65, max(plunge_foam * 0.94, side_foam * 0.80)), 0.0, 1.0);
	vec3 foam_col = mix(vec3(0.18, 0.24, 0.30), mix(vec3(0.76, 0.86, 0.85), vec3(0.88, 0.76, 0.66), dusk * 0.5), daylight);
	color = mix(color, foam_col, total_foam);

	ALBEDO = max(color, vec3(0.0));
	ROUGHNESS = mix(0.06 + 0.09 * rain, 0.66, total_foam);
	SPECULAR = mix(0.62, 0.24, total_foam);
	METALLIC = 0.0;
	ALPHA = clamp(mix(0.82, 0.98, clamp(thickness * 0.55 + total_foam, 0.0, 1.0)), 0.0, 1.0);
}
