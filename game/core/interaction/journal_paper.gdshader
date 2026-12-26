shader_type canvas_item;

uniform vec2 dimensions;
uniform vec4 binding : source_color = vec4(0.09, 0.29, 0.25, 1.0);

float grain(vec2 p) {
	return fract(52.982 * fract(dot(p, vec2(0.06711056, 0.00583715)))) - 0.5;
}

void fragment() {
	vec2 p = UV * dimensions;
	vec2 d = min(p, dimensions - p);
	float spine = abs(p.x - dimensions.x * 0.5);
	float edge = min(d.x, d.y);
	float curl = 5.0 * exp(-spine / 16.0) + 2.5 * sin(UV.x * 6.283) * sin(UV.x * 6.283);
	float rim = min(d.x, d.y + curl);
	float fleck = grain(floor(p)) + grain(floor(p * vec2(0.21, 0.8))) * 0.36;
	vec3 color = binding.rgb * (1.0 + 0.27 * fleck + 0.34 * exp(-abs(edge-2.0)));
	if (abs(edge - 5.0) < 0.6 && mod(max(p.x,p.y) + min(p.x,p.y), 6.0) < 4.0) {
		color = vec3(0.77, 0.58, 0.31);
	}
	if (rim > 10.0) {
		color = vec3(0.82, 0.72, 0.57) * (0.88 + 0.13 * sin(rim * 3.3) + fleck * 0.08);
	}
	if (rim > 16.0) {
		float shade = 1.0 - 0.18 * exp(-spine / 19.0) - 0.22 * exp(-spine / 2.4);
		shade += 0.032 * exp(-abs(spine - 43.0) / 34.0);
		shade -= 0.05 * UV.y + 0.023 * UV.x + 0.044 * exp(-(rim - 16.0) / 7.0);
		color = vec3(0.996, 0.957, 0.86) * (shade + fleck * 0.032);
	}
	// Woven ribbon tucked into the head of the left page.
	vec2 ribbon = vec2(p.x - dimensions.x * 0.5 + 65.0, p.y);
	if (abs(ribbon.x) < 10.0 && ribbon.y < 33.0 + abs(ribbon.x) * 0.7) {
		color = vec3(0.56, 0.19, 0.10) * (1.0 + 0.16 * fleck + 0.13 * cos(ribbon.x * 2.5));
	}
	COLOR = vec4(color, 1.0 - smoothstep(9.0, 10.0, length(max(vec2(10.0)-d, vec2(0.0)))));
}
