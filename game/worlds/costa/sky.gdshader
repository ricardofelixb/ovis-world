shader_type sky;

uniform vec3 sun = vec3(0.42, 0.58, -0.68);
uniform vec3 moon_dir = vec3(0.175, 0.195, -0.965);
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
	for (int i = 0; i < 4; i++) {
		v += a * noise(p);
		p = p * 2.08 + vec2(3.1, 1.7);
		a *= 0.5;
	}
	return v;
}

void sky() {
	vec3 ray = EYEDIR;
	float h = max(0.0, ray.y);
	float clear = 1.0 - cloud;
	float twilight = (1.0 - smoothstep(0.06, 0.36, abs(sun.y))) * clear;
	float facing = max(0.0, dot(ray, normalize(sun)));

	// Mediterranean coastal sky palette:
	// Deep velvety midnight indigo night -> rose-gold/apricot/lavender sunset -> crisp cerulean coastal day.
	vec3 night_top = vec3(0.004, 0.010, 0.032);
	vec3 day_top = vec3(0.09, 0.38, 0.86);
	vec3 top = mix(night_top, day_top, daylight);
	top = mix(top, vec3(0.20, 0.18, 0.38), twilight * 0.58);

	vec3 night_rim = vec3(0.026, 0.056, 0.124);
	vec3 day_rim = vec3(0.76, 0.87, 0.96);
	vec3 rim = mix(night_rim, day_rim, daylight);
	rim = mix(rim, vec3(0.36, 0.42, 0.49) * (0.24 + daylight * 2.1), cloud);
	vec3 sunset_rim = mix(vec3(2.15, 0.68, 0.36), vec3(2.45, 1.12, 0.54), smoothstep(-0.08, 0.16, sun.y));
	rim = mix(rim, sunset_rim * (0.56 + 0.85 * facing), twilight);

	vec3 sky_color = mix(top, rim, exp(-5.2 * h));
	// Warm Mediterranean marine horizon haze: pale sunlit sea-salt cream/azure by day,
	// subtle deep sapphire mist by night, and lavender-rose belt at dusk.
	sky_color += vec3(0.20, 0.17, 0.11) * daylight * clear * exp(-14.5 * h);
	sky_color += vec3(0.012, 0.028, 0.064) * (1.0 - daylight) * clear * exp(-11.0 * h);
	sky_color += vec3(0.76, 0.32, 0.40) * twilight * exp(-abs(h - 0.14) * 5.0);

	// High wispy Mediterranean cirrus & coastal storm cloud banks.
	float drift = still ? 0.0 : TIME * 0.004;
	vec2 p = ray.xz * vec2(0.68, 1.12) / (h + 0.105) + vec2(drift, -drift * 0.4);
	float field = fbm(p);
	float cover = smoothstep(0.58 - 0.46 * cloud, 0.86 - 0.34 * cloud, field) * smoothstep(0.0, 0.09, h);
	cover = max(cover, cloud * 0.88 * smoothstep(0.0, 0.34, h));

	vec3 cloud_night = vec3(0.022, 0.040, 0.076);
	vec3 cloud_day = vec3(0.97, 0.98, 1.00);
	vec3 bank = mix(cloud_night, cloud_day, daylight);
	bank = mix(bank, vec3(0.46, 0.22, 0.32) + vec3(1.25, 0.56, 0.28) * facing, twilight);
	bank = mix(bank, vec3(0.28, 0.33, 0.40) * (0.28 + 1.45 * daylight), cloud * 0.72);
	sky_color = mix(sky_color, bank * (1.28 - field * 0.58 - cloud * 0.30), cover);

	// Velvety midnight indigo starfield + crisp silver crescent moon (ZERO aurora/neon wash).
	float night_depth = smoothstep(0.26, 0.02, daylight);
	float night_clear = night_depth * (1.0 - twilight * 0.92) * (1.0 - cover * 0.82) * smoothstep(0.02, 0.14, h);
	if (night_clear > 0.01) {
		vec2 star_grid = ray.xz / (h + 0.24) * 145.0;
		vec2 cell = floor(star_grid);
		vec2 f = fract(star_grid) - 0.5;
		float rnd = hash(cell);
		if (rnd > 0.984) {
			float d = length(f);
			float star = (1.0 - smoothstep(0.02, 0.24, d)) * ((rnd - 0.984) / 0.016);
			vec3 star_tint = mix(vec3(0.78, 0.88, 1.0), vec3(1.0, 0.94, 0.84), hash(cell + 17.3));
			sky_color += star_tint * star * night_clear * 0.92;
		}
		vec2 fine_grid = ray.xz / (h + 0.28) * 285.0;
		vec2 fcell = floor(fine_grid);
		float frnd = hash(fcell + 41.2);
		if (frnd > 0.990) {
			float fd = length(fract(fine_grid) - 0.5);
			float fstar = (1.0 - smoothstep(0.02, 0.22, fd)) * ((frnd - 0.990) / 0.010);
			sky_color += vec3(0.84, 0.91, 1.0) * fstar * night_clear * 0.50;
		}

		// Crisp silver waxing crescent moon aligned with Coastal sea moon_direction!
		vec3 mdir = normalize(moon_dir);
		float m_dot = max(0.0, dot(ray, mdir));
		vec3 m_right = normalize(cross(mdir, vec3(0.0, 1.0, 0.0)));
		vec3 m_up = normalize(cross(m_right, mdir));
		vec2 m_uv = vec2(dot(ray, m_right), dot(ray, m_up));
		float moon_r = 0.0145;
		float d_main = length(m_uv);
		float d_cut = length(m_uv - vec2(-moon_r * 0.44, moon_r * 0.22));
		float lit_disc = 1.0 - smoothstep(moon_r * 0.88, moon_r * 1.04, d_main);
		float cut_disc = 1.0 - smoothstep(moon_r * 0.82, moon_r * 0.98, d_cut);
		float crescent = clamp(lit_disc - cut_disc, 0.0, 1.0) * step(0.95, m_dot);
		float earthshine = lit_disc * 0.035 * step(0.95, m_dot);
		float halo = pow(max(m_dot, 1e-6), 260.0) * 0.16 + pow(max(m_dot, 1e-6), 32.0) * 0.032;
		sky_color += vec3(0.90, 0.94, 1.00) * (crescent * 3.4 + earthshine + halo) * night_clear * clear;
	}

	// Crisp Mediterranean sun disc & sunlit coastal haze glow.
	float sun_glow = 0.46 * pow(max(facing, 1e-6), 7.0) + 1.25 * pow(max(facing, 1e-6), 180.0);
	sky_color += clear * (1.0 - cover * 0.85)
		* (sun_glow + 6.5 * smoothstep(0.99986, 0.99996, facing))
		* mix(vec3(1.0, 0.58, 0.30), vec3(1.0, 0.96, 0.88), daylight)
		* smoothstep(-0.18, 0.06, sun.y);

	// Subtle distant coastal squall flash.
	sky_color += vec3(0.42, 0.58, 0.86) * flash * 0.32 * pow(max(dot(ray, normalize(vec3(0.10, 0.22, -1.0))), 1e-6), 6.0);

	// Deep Aegean sea hemisphere below horizon blending smoothly through marine horizon haze.
	vec3 ground_deep = mix(vec3(0.016, 0.036, 0.078), vec3(0.22, 0.46, 0.66), daylight);
	vec3 ground = mix(ground_deep, rim, smoothstep(-0.18, 0.0, ray.y) * 0.55);
	COLOR = mix(ground, sky_color, smoothstep(-0.09, 0.018, ray.y));
}
