shader_type sky;

uniform vec3 sun;
uniform float daylight;
uniform float cloud;
uniform float flash;

float hash(vec2 p) {
	vec3 a = fract(p.xyx * vec3(.1031,.1030,.0973));
	a += dot(a, a.yzx + 33.33);
	return fract((a.x + a.y) * a.z);
}

float noise(vec2 p) {
	vec2 i = floor(p), f = smoothstep(0., 1., fract(p));
	return mix(mix(hash(i), hash(i+vec2(1,0)), f.x), mix(hash(i+vec2(0,1)), hash(i+1.), f.x), f.y);
}

void sky() {
	vec3 ray = EYEDIR;
	float h = max(0., ray.y);
	float clear = 1. - cloud;
	float twilight = (1. - smoothstep(.075, .36, abs(sun.y))) * clear;
	float facing = max(0., dot(ray, sun));
	vec3 top = mix(vec3(.002,.006,.022), vec3(.075,.31,.73), daylight);
	vec3 rim = mix(vec3(.026,.064,.137), vec3(.7,.91,1.13), daylight);
	rim = mix(rim, vec3(.16,.22,.33) * (.34 + daylight*3.), cloud);
	rim = mix(rim, vec3(2.1,.56,.148) * (.47 + facing), twilight);
	vec3 sky_color = mix(top, rim, exp(-5.6*h));
	sky_color += vec3(.47,.095,.146)*twilight*exp(-abs(h-.17)*6.);
	// Broken, wind-combed cloud decks recede towards the waterline.
	vec2 p = ray.xz * vec2(.9,1.8) / (h+.065);
	float field = .51*noise(p) + .27*noise(2.3*p) + .14*noise(5.1*p) + .08*noise(12.*p);
	float cover = smoothstep(.48-.4*cloud, .78-.32*cloud, field) * smoothstep(.0,.07,h);
	cover = max(cover, cloud*.9 * smoothstep(0.,.42,h));
	vec3 bank = mix(vec3(.034,.057,.114), vec3(.97,1.07,1.24), daylight);
	bank = mix(bank, vec3(.29,.086,.19)+vec3(1.,.36,.085)*facing, twilight);
	sky_color = mix(sky_color, bank*(1.5-field-cloud*.4), cover);
	float glow = pow(facing,12.) + 1.7*pow(facing,320.);
	sky_color += clear * (1.-cover) * (glow + 7.*smoothstep(.99993,.99997,facing))
		* mix(vec3(1.,.44,.17),vec3(1.,.93,.81),daylight) * smoothstep(-.3,.05,sun.y);
	float moon = max(0., dot(ray, -sun));
	sky_color += vec3(.6,.78,1.) * (smoothstep(.99993,.99997,moon) + .07*pow(moon,210.)) * clear*(1.-cover);
	sky_color += vec3(.32,.48,.84)*flash*pow(max(0.,dot(ray, normalize(vec3(.34,.17,-1)))),9.);
	COLOR = mix(rim*.36, sky_color, smoothstep(-.18,0.,ray.y));
}
