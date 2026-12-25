shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded;

uniform float daylight = 1.0;
uniform float dusk = 0.0;
uniform float rain = 0.0;
uniform bool dim = false;
uniform bool still = false;

varying float v_glow;
varying vec3 v_tint;

void vertex() {
	// INSTANCE_CUSTOM: x = phase [0..1], y = pulse freq, z = drift amplitude (<= 0.40m), w = hue mix.
	float phase = INSTANCE_CUSTOM.x * 6.283185;
	float freq = max(0.35, INSTANCE_CUSTOM.y);
	float amp = clamp(INSTANCE_CUSTOM.z, 0.0, 0.40);
	float hue = INSTANCE_CUSTOM.w;

	// Night & twilight visibility; hide in daylight, reduced_motion (still), or heavy downpour.
	float night = clamp((1.0 - daylight) * 1.15 + dusk * 0.55, 0.0, 1.0);
	float weather = 1.0 - smoothstep(0.45, 0.95, rain);
	float active = still ? 0.0 : (night * weather);

	float t = still ? 0.0 : TIME;
	float s = clamp(0.5 + 0.5 * sin(t * freq + phase), 0.0, 1.0);
	float pulse = 0.20 + 0.80 * (s * s * s);
	if (dim) {
		// reduce_flashes: keep a steady soft low warm ember instead of pulsing.
		pulse = 0.35;
	}
	v_glow = active * pulse;
	v_tint = mix(vec3(1.0, 0.82, 0.32), vec3(0.86, 0.98, 0.42), hue);

	// Strictly bounded Lissajous 3D drift (|dx|,|dy|,|dz| <= amp <= 0.40m).
	vec3 origin = MODEL_MATRIX[3].xyz;
	if (!still) {
		origin += vec3(
			sin(t * 0.42 + phase) * amp,
			sin(t * 0.61 + phase * 1.37) * (amp * 0.65),
			cos(t * 0.37 + phase * 0.83) * amp
		);
	}
	float size = length(MODEL_MATRIX[0].xyz) * (0.75 + 0.45 * pulse);
	vec3 cam_right = INV_VIEW_MATRIX[0].xyz;
	vec3 cam_up = INV_VIEW_MATRIX[1].xyz;
	vec3 world_pos = origin + (cam_right * VERTEX.x + cam_up * VERTEX.y) * size;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(world_pos, 1.0);
}

void fragment() {
	if (v_glow <= 0.002) {
		discard;
	}
	vec2 c = UV * 2.0 - 1.0;
	float d2 = dot(c, c);
	if (d2 >= 1.0) {
		discard;
	}
	float core = exp(-d2 * 10.0);
	float halo = exp(-d2 * 2.8) * 0.55;
	float intensity = (core + halo) * v_glow;
	ALBEDO = v_tint * (2.6 * intensity);
	ALPHA = clamp(intensity, 0.0, 1.0);
}
