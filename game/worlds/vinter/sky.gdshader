shader_type sky;

uniform vec3 sun = vec3(0.42, 0.58, -0.68);
uniform float daylight = 1.0;
uniform float cloud = 0.0;
uniform float flash = 0.0;
uniform bool still = false;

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

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 6; i++) {
		v += a * noise(p);
		p = mat2(vec2(1.64, 1.26), vec2(-1.26, 1.64)) * p + vec2(3.1, 1.7);
		a *= 0.55;
	}
	return v;
}

void sky() {
	vec3 ray = EYEDIR;
	float h = max(0.0, ray.y);
	float clear = 1.0 - cloud;
	float twilight = (1.0 - smoothstep(0.06, 0.36, abs(sun.y))) * clear;
	float facing = max(0.0, dot(ray, sun));

	// Crisp alpine winter palette:
	// Deep starlit arctic navy night -> rosy-gold alpenglow dusk -> pale frosty winter blue day.
	vec3 night_top = vec3(0.003, 0.008, 0.028);
	vec3 day_top = vec3(0.044, 0.215, 0.51);
	vec3 top = mix(night_top, day_top, daylight);

	vec3 night_rim = vec3(0.012, 0.032, 0.078);
	vec3 day_rim = vec3(1.05, 1.22, 1.36);
	vec3 rim = mix(night_rim, day_rim, daylight);
	rim = mix(rim, vec3(0.38, 0.43, 0.50) * (0.26 + daylight * 2.2), cloud);
	vec3 alpenglow_rim = mix(vec3(2.10, 0.62, 0.40), vec3(2.35, 1.04, 0.58), smoothstep(-0.08, 0.14, sun.y));
	rim = mix(rim, alpenglow_rim * (0.55 + 0.85 * facing), twilight);

	vec3 sky_color = mix(top, rim, exp(-6.2 * h));
	// Rosy-violet alpine alpenglow belt across the high peaks.
	sky_color += vec3(0.76, 0.28, 0.34) * twilight * exp(-abs(h - 0.16) * 5.0);

	// High-altitude alpine cirrus & snow-bearing cloud banks.
	vec2 p = ray.xz / (h + 0.10);
	float curl = fbm(p * 3.1);
	float field = fbm(p * vec2(2.3, 1.8) + curl * 0.76);
	float veil = fbm(p * vec2(4.4, 6.8) + 1.6 * field);
	float wisps = smoothstep(0.48, 0.87, veil + (curl - 0.5) * 0.65);
	sky_color += vec3(0.29, 0.28, 0.26) * wisps * daylight * clear * smoothstep(0.08, 0.32, h);
	float cover = smoothstep(0.56 - 0.46 * cloud, 0.81 - 0.30 * cloud, field + 0.18 * (veil - 0.5))
		* smoothstep(0.06, 0.27, h);
	cover = max(cover, cloud * 0.90 * smoothstep(0.0, 0.36, h));

	vec3 cloud_night = vec3(0.024, 0.044, 0.082);
	vec3 cloud_day = vec3(1.58, 1.58, 1.56);
	vec3 bank = mix(cloud_night, cloud_day, daylight);
	bank = mix(bank, vec3(0.42, 0.18, 0.26) + vec3(1.20, 0.52, 0.26) * facing, twilight);
	bank = mix(bank, vec3(0.28, 0.33, 0.39) * (0.30 + 1.50 * daylight), cloud * 0.68);
	sky_color = mix(sky_color, bank * (1.32 - field * 0.64 - cloud * 0.32), cover);

	// Deep starry arctic night sky framing the 3D pleated northern aurora curtains in the valley saddle.
	float night_clear = (1.0 - daylight) * (1.0 - twilight) * (1.0 - cover * 0.82) * smoothstep(0.04, 0.18, h);
	if (night_clear > 0.01) {
		// Rich layered arctic starfield (bright hero stars + fine distant stars).
		vec2 star_grid = ray.xz / (h + 0.24) * 150.0;
		vec2 cell = floor(star_grid);
		vec2 f = fract(star_grid) - 0.5;
		float rnd = hash(cell);
		if (rnd > 0.985) {
			float d = length(f);
			float star = (1.0 - smoothstep(0.02, 0.24, d)) * ((rnd - 0.985) / 0.015);
			vec3 star_tint = mix(vec3(0.76, 0.88, 1.0), vec3(1.0, 0.93, 0.82), hash(cell + 17.3));
			sky_color += star_tint * star * night_clear * 0.95;
		}
		vec2 fine_grid = ray.xz / (h + 0.28) * 290.0;
		vec2 fcell = floor(fine_grid);
		float frnd = hash(fcell + 41.2);
		if (frnd > 0.991) {
			float fd = length(fract(fine_grid) - 0.5);
			float fstar = (1.0 - smoothstep(0.02, 0.22, fd)) * ((frnd - 0.991) / 0.009);
			sky_color += vec3(0.82, 0.90, 1.0) * fstar * night_clear * 0.54;
		}

		// Very subtle dark-teal polar horizon airglow only (3D aurora curtains own the valley sky).
		float airglow_mask = smoothstep(0.10, 0.78, -ray.z) * smoothstep(0.02, 0.08, h) * (1.0 - smoothstep(0.10, 0.18, h));
		sky_color += vec3(0.04, 0.16, 0.15) * airglow_mask * night_clear * (1.0 - cloud * 0.85) * 0.14;
	}

	// Crisp low winter sun disc & alpine diamond-dust scattering glow.
	float glow = 0.25 * pow(facing, 8.0) + 1.35 * pow(facing, 220.0);
	sky_color += clear * (1.0 - cover * 0.85)
		* (glow + 6.0 * smoothstep(0.99988, 0.99996, facing))
		* mix(vec3(1.0, 0.56, 0.30), vec3(1.0, 0.96, 0.88), daylight)
		* smoothstep(-0.20, 0.06, sun.y);

	// Cold arctic moon glow at night.
	float moon = max(0.0, dot(ray, -sun));
	sky_color += vec3(0.66, 0.82, 1.0)
		* (smoothstep(0.99988, 0.99996, moon) * 1.15 + 0.11 * pow(moon, 150.0))
		* clear * (1.0 - cover) * (1.0 - daylight);

	// Subtle frost-gust shimmer during heavy blizzard surges.
	sky_color += vec3(0.36, 0.54, 0.84) * flash * 0.35 * pow(max(0.0, dot(ray, normalize(vec3(0.12, 0.24, -1.0)))), 6.0);

	// Snowy alpine valley ground hemisphere below horizon.
	vec3 ground = mix(vec3(0.035, 0.055, 0.088), vec3(0.62, 0.70, 0.80), daylight);
	COLOR = mix(ground, sky_color, smoothstep(-0.14, 0.02, ray.y));
}
