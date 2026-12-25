shader_type spatial;
render_mode unshaded, fog_disabled, depth_draw_never, cull_disabled, blend_add, skip_vertex_transform;

uniform float hour = 23.0;
uniform float rain : hint_range(0.0, 1.0) = 0.0;
uniform float cloud : hint_range(0.0, 1.0) = 0.0;
uniform bool still = false;
uniform bool dim = false;
uniform bool low_detail = false;
uniform vec3 sun_direction = vec3(0.0, -0.5, -0.5);
uniform float daylight_u = 0.0;
uniform float dusk_u = 0.0;
uniform float firefly_glow_u = 1.0;
uniform vec3 light_dir_u = vec3(0.0, -0.5, -0.5);

varying flat vec4 traits;
varying flat float pulse_v;

void vertex() {
	traits = INSTANCE_CUSTOM;
	float phase = traits.x * 6.2831853;
	float speed = 0.55 + traits.y * 0.85;
	float radius = 0.35 + traits.z * 0.95;

	float vis = still ? 0.0 : firefly_glow_u * (1.0 - rain * 0.55);
	float clock = still ? 0.0 : TIME;

	vec3 drift = vec3(
		sin(clock * speed + phase) * radius,
		sin(clock * speed * 1.37 + phase * 1.9) * radius * 0.42,
		cos(clock * speed * 0.83 + phase * 1.4) * radius
	);

	float raw_pulse = 0.18 + 0.82 * pow(clamp(0.5 + 0.5 * sin(clock * (1.4 + traits.y * 1.8) + phase * 2.3), 0.0, 1.0), 2.8);
	pulse_v = (dim ? 0.58 : raw_pulse) * vis;

	float size = length(MODEL_MATRIX[0].xyz) * (0.75 + 0.45 * pulse_v);
	vec3 center_w = MODEL_MATRIX[3].xyz + drift;
	vec4 center_v = VIEW_MATRIX * vec4(center_w, 1.0);
	float active = step(0.005, vis);
	VERTEX = center_v.xyz + vec3(VERTEX.xy * size * active, 0.0);
}

void fragment() {
	vec2 p = UV - vec2(0.5);
	float r = length(p) * 2.0;
	float core = exp(-r * r * 14.0);
	float halo = exp(-r * r * 3.4) * 0.48;
	float glow = (core + halo) * pulse_v * smoothstep(1.0, 0.65, r);

	vec3 warm_gold = vec3(1.0, 0.88, 0.36);
	vec3 chartreuse = vec3(0.76, 1.0, 0.38);
	vec3 col = mix(warm_gold, chartreuse, traits.w) * (1.55 + 0.85 * core) * glow;

	ALBEDO = pow(max(col, vec3(0.0)), vec3(2.2));
	ALPHA = clamp(glow, 0.0, 1.0);
}
