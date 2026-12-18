shader_type spatial;

float disc(vec2 p, float radius) {
	float edge = max(fwidth(length(p)), 0.009);
	return 1.0 - smoothstep(radius - edge, radius + edge, length(p));
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float amber = smoothstep(-0.45, 0.62, p.y);
	float rays = sin(atan(p.y, p.x) * 39.0 + length(p) * 10.0);
	vec3 iris = mix(vec3(0.026, 0.009, 0.006), vec3(0.204, 0.074, 0.021), amber);
	vec3 ink = vec3(0.009, 0.004, 0.006);
	vec3 lens = mix(vec3(1.0), ink, disc(p, 0.831));
	lens = mix(lens, iris * (1.0 + 0.1 * rays), disc(p, 0.757));
	lens = mix(lens, ink, disc(p, 0.563));
	float glint = disc(p + vec2(0.22, 0.24), 0.137) + disc(p - vec2(0.27, 0.21), 0.055);
	ALBEDO = mix(lens, vec3(1.0), glint);
	EMISSION = vec3(glint * 0.88);
	ROUGHNESS = 0.16;
	CLEARCOAT = 0.85;
	CLEARCOAT_ROUGHNESS = 0.08;
}
