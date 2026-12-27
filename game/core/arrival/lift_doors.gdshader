shader_type canvas_item;
render_mode unshaded;

uniform float closed;
uniform float latch;
uniform float glint_y;
uniform float radius;
uniform float dial_y;

// Soft strips of reflected ceiling light and sharp, turned edges.
float strip(float distance_to_light, float width) {
	float d = distance_to_light / width;
	return 1.0 / (1.0 + d * d);
}

vec3 brass(float value) {
	return vec3(0.30, 0.165, 0.075) + vec3(0.78, 0.64, 0.415) * value
		+ vec3(0.12, 0.20, 0.37) * smoothstep(0.8, 1.5, value);
}

vec3 panel(vec2 p, float width, float pixel, float light) {
	float x = p.x;
	float y = p.y;
	float sweep = (closed - 1.0) * 0.15;
	float lamp = strip(x - width * 0.46 + sweep, 0.21) * strip(y + 0.49, 0.32);
	float glint = strip(y + 0.35 - sweep - 0.17 * x, 0.13) + 0.6 * strip(y - 0.4 + sweep, 0.17);
	// Recessed vertical flutes in the outer stile, with a stepped shoulder.
	float shoulder = max(abs(y) - 0.29, 0.0);
	float stile = x - width * 0.72 + min(shoulder, 0.095);
	float rib = sin(310.0 * x);
	float flutes = smoothstep(0.0, 0.008, stile);
	float lacquer = 0.46 + 1.55 * lamp + 0.27 * glint + 0.6 * strip(x - 0.055, 0.05);
	lacquer *= 1.0 + flutes * (0.19 * rib - 0.30);
	lacquer *= 1.0 - 0.63 * strip(stile, 0.014) - 0.65 * strip(x - 0.034, 0.008);
	vec3 paint = vec3(0.012, 0.031, 0.04) + vec3(0.072, 0.18, 0.185) * lacquer;
	paint += vec3(0.13, 0.155, 0.135) * strip(x - width * 0.32 - sweep + 0.14 * y, 0.046) * lamp;
	paint += vec3(0.08, 0.07, 0.045) * glint * strip(x - 0.018, 0.044);
	// The brass reveal is rolled at the leading edge, dark at the gasket.
	float reveal = abs(x - 0.015);
	float inlay = min(abs(stile), min(abs(stile + 0.012), abs(x - 0.053)));
	float metal = max(1.0 - smoothstep(0.008, 0.008 + pixel, reveal),
		1.0 - smoothstep(0.0006, 0.0006 + pixel, inlay));
	float bevel = strip(x - 0.011, 0.002) - 0.22 * strip(x - 0.021, 0.003);
	paint += vec3(0.16, 0.09, 0.03) * light * strip(reveal, 0.032);
	paint = mix(paint, brass(0.14 + 0.56 * glint + 0.63 * bevel + light * strip(reveal, 0.05)), metal);
	paint *= 0.14 + 0.86 * smoothstep(0.003, 0.008, x);
	return paint * (1.0 - 0.42 * smoothstep(0.66, 1.05, x / width));
}

vec3 indicator(vec2 p, vec3 under, float aa, float light) {
	float r = length(p);
	float spec = abs(dot(p, vec2(0.64, -0.77)) + 0.15 * closed);
	vec3 rim = brass(0.18 + 0.32 * spec + 0.58 * strip(spec - 0.84, 0.12) + light * 0.65
		+ 0.52 * strip(r - 0.986, 0.006) - 0.38 * strip(r - 0.938, 0.009));
	vec3 enamel = vec3(0.037, 0.073, 0.085) + vec3(0.047, 0.086, 0.086) * strip(p.y + 0.74, 0.58);
	enamel *= 1.0 - 0.66 * smoothstep(0.77, 0.94, r);
	enamel += brass(spec + light) * (0.64 * strip(r - 0.874, aa) + 0.07 * strip(r - 0.91, 0.025));
	vec3 face = mix(enamel, rim, smoothstep(0.93 - aa, 0.93, r));
	// A narrow return along the cut disappears as the two halves seat.
	float cut = smoothstep(0.0, 0.015, 1.0 - closed);
	face *= 1.0 - cut * 0.8 * strip(p.x, 0.018);
	face += brass(0.56) * cut * strip(abs(p.x) - 0.026, aa);
	under *= smoothstep(0.93, 1.24, length(p - vec2(0.0, 0.048)));
	return mix(face, under, smoothstep(1.0 - aa, 1.0, r));
}

void fragment() {
	vec2 size = 1.0 / SCREEN_PIXEL_SIZE;
	vec2 center = (UV - 0.5) * size;
	float pixel = 1.0 / min(size.x, size.y);
	float edge = abs(center.x) - 0.5 * size.x * (1.0 - closed);
	float shade = closed * (0.44 + 0.46 * strip(edge * pixel, 0.04));
	vec3 color = vec3(0.008, 0.016, 0.02);
	if (edge >= 0.0) {
		float y = UV.y * size.y - dial_y;
		float light = latch * (0.26 + 0.84 * strip(y * pixel - glint_y, 0.075));
		color = panel(vec2(edge, center.y) * pixel, 0.5 * size.x * pixel, pixel, light);
		// Each door carries half the dial. Nothing spans the open seam.
		vec2 p = vec2(sign(center.x) * edge, y) / radius;
		if (abs(p.x) < 1.25 && abs(p.y) < 1.3) {
			color = indicator(p, color, 1.0 / radius, light);
		}
		shade = 1.0;
	}
	// Fine satin grain breaks up banding in the dark lacquer.
	color += (fract(52.982 * fract(dot(FRAGCOORD.xy, vec2(0.06711, 0.00584)))) - 0.5) * 0.014;
	COLOR = vec4(color, shade);
}
