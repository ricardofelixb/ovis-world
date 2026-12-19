shader_type spatial;
render_mode cull_disabled, diffuse_burley;

uniform bool low_detail = false;

float grain(vec2 p) {
	vec3 q = fract(p.xyx * vec3(.1031, .1030, .0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float noise2d(vec2 p) {
	vec2 i = floor(p);
	vec2 t = smoothstep(vec2(0.), vec2(1.), fract(p));
	return mix(mix(grain(i), grain(i + vec2(1,0)), t.x),
		mix(grain(i + vec2(0,1)), grain(i + 1.), t.x), t.y);
}

float line(float d, float width) {
	float soften = max(.0001, .65 * fwidth(d));
	return 1. - smoothstep(width - soften, width + soften, abs(d));
}

void fragment() {
	vec3 pigment = COLOR.rgb;
	float finish = COLOR.a;
	float rough = .82;
	float relief = 0.;
	if (finish < .12) {
		// Wheel marks, iron flecks and fine grog in unglazed stoneware.
		vec2 clay = UV * vec2(1.5, 1.);
		float pits = noise2d(clay * 610.);
		float throw_mark = noise2d(clay * vec2(6., 260.));
		float fleck = smoothstep(.81, .96, pits);
		pigment *= .90 + .07 * noise2d(clay * 24.) + .065 * throw_mark + .065 * pits - .29 * fleck;
		rough = .69 + .23 * pits;
		relief = throw_mark * .00018 + pits * .00018 - fleck * .00035;
	} else if (finish < .37) {
		float chips = noise2d(UV * 137.);
		float dirt = noise2d(UV * 480.);
		pigment *= .44 + .7 * chips + .45 * dirt + .9 * smoothstep(.81, .94, chips);
		relief = chips * .006 + dirt * .002;
		rough = .96;
	} else if (finish < .62) {
		vec2 fiber = UV * vec2(271., 47.);
		fiber.x += noise2d(fiber * .23) * 4.;
		float flake = noise2d(fiber);
		float groove = noise2d(fiber * vec2(2.2, 1.7));
		float scar = noise2d(UV * 144.);
		float wood = smoothstep(.0, .14, pigment.r - pigment.g);
		pigment *= mix(1., .47 + .44 * flake + .27 * groove + .34 * scar, .18 + .82 * wood);
		relief = (.0015 * flake + .00068 * groove + .00048 * scar) * wood;
	} else {
		bool broad = finish > .87;
		float x = abs(UV.x);
		float t = broad ? UV.y * .125 : UV.y;
		float age = noise2d(UV * vec2(4., 2.));
		float midrib = line(UV.x, (broad ? .018 : .043) * (1.22 - t));
		float y = (broad ? UV.y : 8. * t) - .12 * x * (1. - x);
		float lateral = line(fract(y + .025 * age) - .5, .024 * (1. - x));
		float net = low_detail ? 0. : line(fract(7. * y + .48 * age) - .5, .07);
		float veins = midrib + (.63 * lateral + .17 * net) * (1. - .8 * x);
		float edge = smoothstep(.93, 1., x);
		float speckle = low_detail ? .5 : noise2d(UV * vec2(41., 12.));
		pigment *= .83 + .27 * age + .09 * edge + .09 * speckle;
		pigment += vec3(.21, .17, .042) * veins;
		if (!FRONT_FACING) {
			pigment = mix(pigment, vec3(.71, .75, .63), broad ? .17 : .4);
		}
		rough = (broad ? .375 : .51) + .16 * age + .10 * veins;
		relief = (broad ? .0011 : .00009) * (veins + .42 * age);
	}
	if (!low_detail) {
		// Height derivatives in view space avoid an extra normal map and texture reads.
		vec3 dx = dFdx(VERTEX);
		vec3 dy = dFdy(VERTEX);
		vec3 s = cross(dy, NORMAL);
		vec3 r = cross(NORMAL, dx);
		float det = dot(dx, s);
		vec3 gradient = dFdx(relief) * s + dFdy(relief) * r;
		NORMAL = normalize(NORMAL - sign(det) * gradient / max(abs(det), 1e-10));
	}
	// MSAA can extrapolate pigment below zero at a leaf edge. NaNs spread through glow.
	pigment = max(pigment, vec3(0.));
	ALBEDO = OUTPUT_IS_SRGB ? pigment : pow(pigment, vec3(2.2));
	ROUGHNESS = rough;
	SPECULAR = .37;
}
