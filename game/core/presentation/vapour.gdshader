shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, world_vertex_coords;

uniform bool smoke;
uniform vec4 origins[32]; // World position and density at birth, newest first.
uniform vec2 clock; // Seconds and fraction of a row since the last sample.

varying float age;
varying float density;

void vertex() {
	int row = int(round(UV.y * 31.0));
	vec4 source = origins[row];
	age = clamp((float(row - 1) + clock.y) / 30.0, 0.0, 1.0);
	density = source.w;
	// Break the strip rather than draw a line across a snapped-back mug.
	if (distance(source.xyz, origins[max(row - 1, 0)].xyz) > 0.12 ||
			distance(source.xyz, origins[min(row + 1, 31)].xyz) > 0.12) {
		density = 0.0;
	}
	float t = clock.x;
	float curl = 11.0 * age - 2.6 * t + 0.8 * sin(age * 6.0 - t);
	vec2 drift = vec2(0.018, 0.012) + 0.038 * vec2(sin(curl), cos(curl * 0.73));
	float width = 0.036 + 0.043 * age;
	float rise = 0.205;
	if (smoke) {
		drift = 2.0 * drift + vec2(0.065, 0.015);
		rise = 0.42;
		width = (0.012 + 0.09 * age) * (0.7 + 0.55 * density);
	}
	vec3 center = source.xyz + age * vec3(drift.x, rise, drift.y);
	VERTEX = center + INV_VIEW_MATRIX[0].xyz * width * (UV.x * 2.0 - 1.0);
}

void fragment() {
	// Two fine filaments fold through a softer envelope as they rise.
	float x = UV.x * 2.0 - 1.0;
	float flow = age * 13.0 - clock.x * 3.4;
	float wave = sin(flow + 1.3 * sin(0.61 * flow + clock.x));
	float fold = sin(1.42 * flow - 0.73 * clock.x + 1.6 * wave);
	float a = (x - 0.31 * wave) / (0.20 + 0.07 * fold + age * 0.18);
	float b = (x + 0.36 * fold) / (0.14 + age * 0.23);
	float mist = exp(-a*a) + 0.65 * exp(-b*b) + 0.25 * exp(-4.0*x*x);
	float fade = smoothstep(0.0, 0.09, age) * (1.0 - smoothstep(0.18, 1.0, age));
	ALBEDO = smoke ? vec3(0.77, 0.83, 0.91) : vec3(1.0, 0.94, 0.87);
	ALPHA = 0.15 * density * fade * mist * (1.0 - smoothstep(0.72, 1.0, abs(x)));
}
