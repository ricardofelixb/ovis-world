shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;

uniform float rain = 0.0;
uniform float daylight = 1.0;
uniform float dusk = 0.0;
uniform float cloud = 0.0;
uniform bool still = false;
uniform bool low_detail = false;
uniform float flow_speed = 1.45;
uniform float stream_density = 1.0;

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
		p = p * vec2(2.05, 1.92) + vec2(5.7, 11.3);
		a *= 0.5;
	}
	return v;
}

void vertex() {
	float t = still ? 0.0 : TIME;
	// Subtle billowing water-curtain undulation down the drop.
	float wave = sin(UV.y * 10.0 - t * 6.5 + UV.x * 5.0) * 0.08 * sin(UV.y * PI);
	VERTEX += NORMAL * wave;
}

void fragment() {
	float t = still ? 0.0 : TIME;

	// The mesh encodes flight time along V, with height proportional to time squared.
	float age = clamp(UV.y, 0.0, 1.0);
	float drop = age * age;
	// Vary the volume during storms without rescaling elapsed time.
	float travel = age - t * flow_speed * 0.40;
	float seed = stream_density * 13.7;
	float x = UV.x + seed;
	float eddy = fbm(vec2(x * 13.0, travel * 8.0));
	float turbulent = smoothstep(0.03, 0.93, drop);
	x += (eddy - 0.47) * (0.039 + turbulent * 0.27);

	// Channels cut into the lip keep independent streams visible through the spray.
	float channel = vnoise(vec2(x * 17.0, seed + age * 0.7));
	float along = travel + 0.056 * (eddy - 0.5);
	float surge = fbm(vec2(x * 24.0, along * 10.0));
	float drift = fbm(vec2(x * 5.0, along * 15.0));
	float threads = low_detail ? surge : fbm(vec2(x * 92.0, along * 23.0));
	float spray = low_detail ? surge : vnoise(vec2(x * 165.0, along * 310.0));
	float fringe = min(UV.x, 1.0 - UV.x);
	float edge = smoothstep(0.0, 0.12 + 0.19 * turbulent, fringe + (eddy - 0.64) * 0.52);
	edge *= smoothstep(0.0, 0.065, fringe);
	float boil = smoothstep(0.78, 1.02, drop + (eddy - 0.5) * 0.25);
	float liquid = channel * 0.30 + surge * 0.35 + threads * 0.29 + drift * 0.33;
	float breakup = mix(threads, spray, turbulent * 0.68);
	float foam = smoothstep(0.32, 0.88, liquid + (breakup - 0.5) * 0.52 + 0.19 * boil);
	vec3 core = vec3(0.075, 0.177, 0.169);
	vec3 air = mix(vec3(0.88, 0.95, 0.99), vec3(1.0, 0.82, 0.63), dusk * 0.5);
	vec3 col = mix(core, air, foam) * mix(0.53, 1.44, breakup);
	col *= mix(vec3(0.32, 0.42, 0.54), vec3(1.0), daylight) * (1.0 - cloud * 0.13);

	// Soft depth fade where waterfall enters rock crevices or the plunge pool.
	float depth_fade = 1.0;
	float raw_depth = texture(depth_tex, SCREEN_UV).x;
	if (raw_depth > 0.0001 && raw_depth < 0.9999) {
		vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, raw_depth);
		vec4 view_pos = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
		float inv_w = 1.0 / (abs(view_pos.w) > 1e-5 ? view_pos.w : 1.0);
		float diff = -(view_pos.z * inv_w) - (-VERTEX.z);
		if (diff > -0.25 && diff < 20.0) {
			depth_fade = smoothstep(-0.08, 0.65, diff);
		}
	}

	// Blend into the airborne spray in the last quarter of the drop.
	float density = smoothstep(0.26, 0.77, liquid + boil * 0.12 + 0.09 * rain);
	float alpha = edge * depth_fade * density * stream_density;
	alpha *= 1.0 - smoothstep(0.73, 1.0, drop) * (0.65 - 0.5 * breakup);
	alpha += turbulent * smoothstep(0.63, 0.95, spray) * edge * 0.48 * depth_fade;
	ALBEDO = col;
	EMISSION = col * (0.084 + 0.19 * daylight) * foam;
	ROUGHNESS = mix(0.18, 0.58, foam);
	SPECULAR = 0.45;
	ALPHA = clamp(alpha, 0.0, 0.95);
}
