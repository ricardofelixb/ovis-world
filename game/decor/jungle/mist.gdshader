shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;

uniform float rain = 0.0;
uniform float daylight = 1.0;
uniform float dusk = 0.0;
uniform float cloud = 0.0;
uniform bool still = false;
uniform bool low_detail = false;

varying float v_life_env;
varying float v_seed;
varying float v_alpha_scale;
varying float v_view_z;
varying flat float v_spray;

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
	// INSTANCE_CUSTOM: x = phase [0..1], y = speed, z = drift height (m), w = opacity scale.
	float phase = INSTANCE_CUSTOM.x;
	float speed = max(0.02, INSTANCE_CUSTOM.y);
	float rise = INSTANCE_CUSTOM.z;
	v_alpha_scale = max(0.05, INSTANCE_CUSTOM.w);
	v_seed = phase * 37.3;

	float t = still ? 0.0 : TIME;
	float life = fract(phase + t * speed);
	// Smooth sin(life * PI) fade: zero value AND zero slope at wrap -> ZERO snap!
	float s = sin(life * PI);
	v_life_env = s * s;

	// Extract world scale and origin from MODEL_MATRIX, then billboard softly toward camera.
	vec3 sx = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	vec3 origin = MODEL_MATRIX[3].xyz;
	// Gentle upward & outward billowing drift over particle life.
	float drift_y = life * rise;
	float drift_x = sin(phase * 17.0 + life * 3.2) * (0.45 + 0.35 * life);
	float drift_z = cos(phase * 11.0 + life * 2.6) * (0.35 + 0.35 * life);
	// Short flights are impact spray. The larger plumes drift up through them.
	v_spray = step(0.5, speed);
	if (v_spray > 0.5) {
		float angle = phase * 137.5;
		drift_x = sin(angle) * life * 1.8;
		drift_z = cos(angle) * life * 1.8;
		drift_y = 4.0 * rise * life * (1.0 - life);
		v_life_env = s;
	}
	origin += vec3(drift_x, drift_y, drift_z);

	// Grow gently as mist plume expands.
	float grow = 0.72 + 0.58 * life;
	float ang = phase * 6.283185 + life * 0.45 * (phase > 0.5 ? 1.0 : -1.0);
	float ca = cos(ang);
	float sa = sin(ang);
	vec2 rot_xy = vec2(VERTEX.x * ca - VERTEX.y * sa, VERTEX.x * sa + VERTEX.y * ca) * (sx.xy * grow);

	vec3 cam_right = INV_VIEW_MATRIX[0].xyz;
	vec3 cam_up = INV_VIEW_MATRIX[1].xyz;
	vec3 world_pos = origin + cam_right * rot_xy.x + cam_up * rot_xy.y;
	vec4 view_pos = VIEW_MATRIX * vec4(world_pos, 1.0);
	v_view_z = -view_pos.z;
	POSITION = PROJECTION_MATRIX * view_pos;
}

void fragment() {
	vec2 centered = UV * 2.0 - 1.0;
	float r2 = dot(centered, centered);
	if (r2 >= 1.0) {
		discard;
	}
	float radial = pow(1.0 - r2, 1.75);

	float puff = 0.72;
	if (!low_detail) {
		float n1 = vnoise(UV * 3.4 + vec2(v_seed, v_seed * 0.7));
		float n2 = vnoise(UV * 6.8 - vec2(v_seed * 1.3, v_seed * 0.4));
		puff = smoothstep(0.18, 0.86, n1 * 0.65 + n2 * 0.35);
		if (v_spray > 0.5) {
			puff *= 0.55 + 1.4 * vnoise(UV * 17.0 + v_seed);
		}
	}

	// Soft scene depth fade so mist NEVER cuts hard lines against rocks, cliffs, or water!
	float depth_fade = 1.0;
	float raw_depth = texture(depth_tex, SCREEN_UV).x;
	if (raw_depth > 0.0001 && raw_depth < 0.9999) {
		vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, raw_depth);
		vec4 view_pos = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
		float inv_w = 1.0 / (abs(view_pos.w) > 1e-5 ? view_pos.w : 1.0);
		float scene_z = -(view_pos.z * inv_w);
		float frag_z = v_view_z;
		float delta = scene_z - frag_z;
		if (delta < 25.0) {
			depth_fade = smoothstep(0.0, 2.2, delta);
		}
	}

	vec3 day_col = vec3(0.84, 0.91, 0.89);
	vec3 dusk_col = vec3(0.92, 0.76, 0.64);
	vec3 night_col = vec3(0.078, 0.127, 0.18);
	vec3 mist_col = mix(night_col, mix(day_col, dusk_col, dusk * 0.55), daylight);
	mist_col = mix(mist_col, mist_col * 0.82, cloud * 0.4);

	float rain_boost = 1.0 + 0.35 * rain;
	float alpha = radial * puff * v_life_env * depth_fade * v_alpha_scale * rain_boost;
	ALBEDO = max(mist_col, vec3(0.0));
	ALPHA = clamp(alpha, 0.0, 0.20 + v_spray * 0.56);
}
