shader_type sky;

uniform vec3 sun = vec3(0.45, 0.72, -0.52);
uniform float daylight = 1.0;
uniform float cloud = 0.0;
uniform float flash = 0.0;

float hash(vec2 p) {
	vec3 a = fract(p.xyx * vec3(0.1031, 0.1030, 0.0973));
	a += dot(a, a.yzx + 33.33);
	return fract((a.x + a.y) * a.z);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = smoothstep(0.0, 1.0, fract(p));
	return mix(
		mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
		mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x),
		f.y
	);
}

void sky() {
	vec3 ray = EYEDIR;
	float h = max(0.0, ray.y);
	float clear = 1.0 - cloud;
	float twilight = (1.0 - smoothstep(0.06, 0.34, abs(sun.y))) * clear;
	float facing = max(0.0, dot(ray, sun));

	// Tropical zenith & humid turquoise-warm horizon palette:
	// deep starlit indigo canopy night -> pale-gold dawn -> crisp turquoise daylight -> rich amber-coral sunset.
	vec3 night_top = vec3(0.004, 0.011, 0.028);
	vec3 day_top = vec3(0.08, 0.42, 0.76);
	vec3 top = mix(night_top, day_top, daylight);

	vec3 night_rim = vec3(0.024, 0.056, 0.096);
	vec3 day_rim = vec3(0.68, 0.90, 0.96);
	vec3 rim = mix(night_rim, day_rim, daylight);
	rim = mix(rim, vec3(0.24, 0.31, 0.33) * (0.28 + daylight * 2.5), cloud);
	vec3 golden_rim = mix(vec3(1.85, 0.62, 0.24), vec3(2.15, 0.92, 0.42), smoothstep(-0.08, 0.14, sun.y));
	rim = mix(rim, golden_rim * (0.45 + 0.85 * facing), twilight);

	vec3 sky_color = mix(top, rim, exp(-4.8 * h));
	// Warm coral-peach tropical twilight belt above the canopy ridge.
	sky_color += vec3(0.56, 0.16, 0.18) * twilight * exp(-abs(h - 0.16) * 5.8);

	// Soft tropical cumulus cloud decks drifting across the valley.
	vec2 p = ray.xz * vec2(0.75, 1.25) / (h + 0.085);
	float field = 0.50 * noise(p) + 0.27 * noise(2.2 * p + vec2(3.1, 1.7))
		+ 0.15 * noise(4.9 * p - vec2(1.4, 5.2)) + 0.08 * noise(10.8 * p);
	float cover = smoothstep(0.50 - 0.42 * cloud, 0.80 - 0.32 * cloud, field) * smoothstep(0.0, 0.08, h);
	cover = max(cover, cloud * 0.92 * smoothstep(0.0, 0.38, h));

	vec3 cloud_night = vec3(0.032, 0.054, 0.088);
	vec3 cloud_day = vec3(0.98, 1.02, 1.04);
	vec3 bank = mix(cloud_night, cloud_day, daylight);
	bank = mix(bank, vec3(0.36, 0.14, 0.20) + vec3(1.25, 0.48, 0.14) * facing, twilight);
	bank = mix(bank, vec3(0.20, 0.26, 0.29) * (0.32 + 1.55 * daylight), cloud * 0.65);
	sky_color = mix(sky_color, bank * (1.38 - field * 0.72 - cloud * 0.35), cover);

	// Crisp subtle tropical night starfield in clear patches above the canopy.
	float night_clear = (1.0 - daylight) * (1.0 - twilight) * clear * (1.0 - cover) * smoothstep(0.12, 0.42, h);
	if (night_clear > 0.01) {
		vec2 star_grid = ray.xz / (h + 0.25) * 145.0;
		vec2 cell = floor(star_grid);
		vec2 f = fract(star_grid) - 0.5;
		float rnd = hash(cell);
		if (rnd > 0.992) {
			float d = length(f);
			float star = (1.0 - smoothstep(0.02, 0.24, d)) * ((rnd - 0.992) / 0.008);
			vec3 star_tint = mix(vec3(0.75, 0.88, 1.0), vec3(1.0, 0.92, 0.78), hash(cell + 17.3));
			sky_color += star_tint * star * night_clear * 0.72;
		}
	}

	// Warm solar disc & humid Mie scattering glow.
	float glow = 0.65 * pow(facing, 9.0) + 1.45 * pow(facing, 240.0);
	sky_color += clear * (1.0 - cover * 0.85)
		* (glow + 6.5 * smoothstep(0.99988, 0.99996, facing))
		* mix(vec3(1.0, 0.50, 0.20), vec3(1.0, 0.95, 0.84), daylight)
		* smoothstep(-0.22, 0.06, sun.y);

	// Moonlit silver canopy glow at night.
	float moon = max(0.0, dot(ray, -sun));
	sky_color += vec3(0.62, 0.82, 1.0)
		* (smoothstep(0.99988, 0.99996, moon) * 1.1 + 0.09 * pow(moon, 160.0))
		* clear * (1.0 - cover) * (1.0 - daylight);

	// Tropical sheet lightning behind the northern waterfall ridge.
	sky_color += vec3(0.42, 0.62, 0.96) * flash * pow(max(0.0, dot(ray, normalize(vec3(0.18, 0.22, -1.0)))), 7.0);

	// Warm misty jungle valley ground hemisphere below horizon.
	vec3 ground = mix(vec3(0.015, 0.032, 0.030), vec3(0.16, 0.27, 0.21), daylight);
	COLOR = mix(ground, sky_color, smoothstep(-0.14, 0.02, ray.y));
}
