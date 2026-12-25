shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded;

// Gentle layered falling alpine snowflakes drifting softly in the mountain breeze.
// Ramps up smoothly with snow_amount, pauses cleanly when still (reduced_motion).

uniform float snow_amount = 0.0;
uniform float daylight = 1.0;
uniform float alpenglow = 0.0;
uniform vec3 sun_color : source_color = vec3(1.0, 0.96, 0.90);
uniform vec3 sky_tint : source_color = vec3(0.56, 0.72, 0.92);
uniform float fall_height = 24.0;
uniform float fall_speed = 1.65;
uniform bool still = false;

varying float v_alpha;
varying vec3 v_tint;
varying float v_soft;

void vertex() {
	// INSTANCE_CUSTOM: x = phase [0..1], y = speed factor [0.65..1.35], z = drift amp [0.3..1.1], w = flake threshold [0..1]
	float phase = INSTANCE_CUSTOM.x * 6.283185;
	float speed = max(0.4, INSTANCE_CUSTOM.y) * fall_speed;
	float drift = INSTANCE_CUSTOM.z;
	float thresh = INSTANCE_CUSTOM.w;

	// Progressive flake activation as snow_amount ramps from light flurry (0.05) to full winter snow (1.0)!
	float active = smoothstep(thresh * 0.85, thresh * 0.85 + 0.18, snow_amount);
	float t = still ? 0.0 : TIME;

	vec3 base_pos = MODEL_MATRIX[3].xyz;
	// Smooth wrap-around vertical fall inside [base_y - fall_height*0.5, base_y + fall_height*0.5].
	float y_cycle = fract(INSTANCE_CUSTOM.x - (t * speed) / max(fall_height, 1.0));
	float y_offset = (y_cycle - 0.5) * fall_height;
	float fade_ends = smoothstep(0.0, 0.12, y_cycle) * (1.0 - smoothstep(0.88, 1.0, y_cycle));

	// Soft lazy sinusoidal alpine breeze drift.
	float dx = sin(t * 0.65 + phase) * drift + cos(t * 0.28 + phase * 1.7) * drift * 0.45;
	float dz = cos(t * 0.54 + phase * 1.2) * drift * 0.75;
	vec3 world_center = base_pos + vec3(dx, y_offset, dz);

	float flake_size = length(MODEL_MATRIX[0].xyz) * (0.78 + 0.35 * sin(phase * 3.0));
	vec3 cam_right = INV_VIEW_MATRIX[0].xyz;
	vec3 cam_up = INV_VIEW_MATRIX[1].xyz;
	vec3 world_pos = world_center + (cam_right * VERTEX.x + cam_up * VERTEX.y) * flake_size;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(world_pos, 1.0);

	// Distance softening so very close flakes stay delicate & never blob out the camera.
	float cam_dist = length(CAMERA_POSITION_WORLD - world_center);
	float near_fade = smoothstep(1.2, 3.6, cam_dist);
	float far_fade = 1.0 - smoothstep(32.0, 58.0, cam_dist);

	v_alpha = active * fade_ends * near_fade * far_fade * (0.55 + 0.35 * snow_amount);
	vec3 day_flake = mix(vec3(0.90, 0.94, 0.99), sun_color, alpenglow * 0.42);
	vec3 night_flake = mix(vec3(0.44, 0.56, 0.74), sky_tint * 0.85, 0.35);
	v_tint = mix(night_flake, day_flake, daylight);
	v_soft = 0.65 + 0.35 * fract(INSTANCE_CUSTOM.x * 13.7);
}

void fragment() {
	if (v_alpha <= 0.005) {
		discard;
	}
	vec2 p = UV * 2.0 - 1.0;
	float d2 = dot(p, p);
	if (d2 >= 1.0) {
		discard;
	}
	float disc = exp(-d2 * (3.2 + 2.5 * v_soft));
	float core = 1.0 - smoothstep(0.0, 0.65, sqrt(max(d2, 0.0)));
	float a = clamp((disc * 0.75 + core * 0.45) * v_alpha, 0.0, 0.92);
	ALBEDO = v_tint;
	ALPHA = a;
}
