shader_type spatial;
render_mode unshaded, fog_disabled, depth_draw_never, cull_disabled, blend_mix;

uniform float hour = 14.0;
uniform float rain : hint_range(0.0, 1.0) = 0.0;
uniform float cloud : hint_range(0.0, 1.0) = 0.0;
uniform bool still = false;
uniform bool dim = false;
uniform bool low_detail = false;
uniform vec3 sun_direction = vec3(0.0, 0.7, -0.7);
uniform float daylight_u = 1.0;
uniform float dusk_u = 0.0;
uniform vec3 light_dir_u = vec3(0.0, 0.7, -0.7);

varying flat vec4 traits;
varying vec3 world_pos;
varying vec3 world_normal;
varying flat float clock;
varying flat float cycle_fade;

float hash(vec2 p) {
	vec3 a = fract(p.xyx * vec3(0.1031, 0.1030, 0.0973));
	a += dot(a, a.yzx + 33.33);
	return fract((a.x + a.y) * a.z);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 t = smoothstep(vec2(0.0), vec2(1.0), fract(p));
	return mix(
		mix(hash(i), hash(i + vec2(1.0, 0.0)), t.x),
		mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), t.x),
		t.y
	);
}

void vertex() {
	traits = INSTANCE_CUSTOM;
	clock = still ? 0.0 : TIME;
	float phase = traits.x * 6.2831853;
	float drift_spd = 0.25 + traits.y * 0.22;
	vec3 pos = VERTEX;
	if (!still) {
		float life = fract(clock * 0.065 * drift_spd + traits.x);
		pos.x += sin(clock * drift_spd + phase) * 0.18;
		pos.y += (life - 0.5) * 0.42;
		cycle_fade = sin(life * 3.14159265);
	} else {
		cycle_fade = 1.0;
	}
	world_pos = (MODEL_MATRIX * vec4(pos, 1.0)).xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	VERTEX = pos;
}

void fragment() {
	float seed = traits.x;
	float opacity_weight = max(0.15, traits.z);

	vec2 centered = UV - vec2(0.5);
	float r = length(centered * vec2(1.0, 1.15));
	float mask = smoothstep(0.50, 0.10, r);

	vec2 p = UV * vec2(2.6, 2.2) + vec2(seed * 13.7 + sin(clock * 0.12 + seed * 6.0) * 0.25, -clock * 0.14);
	float n1 = noise(p);
	float n2 = low_detail ? 0.5 : noise(p * 2.1 + vec2(n1 * 0.6, -clock * 0.19));
	float billow = smoothstep(0.24, 0.84, n1 * 0.65 + n2 * 0.35);

	// Softly attenuate cards viewed nearly edge-on to avoid popping.
	vec3 view_dir = normalize(CAMERA_POSITION_WORLD - world_pos);
	float facing = smoothstep(0.08, 0.45, abs(dot(normalize(world_normal), view_dir)));

	vec3 mist_col = mix(vec3(0.20, 0.30, 0.42), vec3(0.84, 0.92, 0.95), daylight_u);
	mist_col = mix(mist_col, vec3(0.52, 0.58, 0.64) * (0.45 + daylight_u * 0.9), cloud * 0.65);
	mist_col += vec3(0.45, 0.18, 0.07) * dusk_u;

	float density = (0.24 + rain * 0.14) * opacity_weight * cycle_fade;
	float alpha = clamp(mask * billow * facing * density, 0.0, 0.48);

	ALBEDO = pow(max(mist_col, vec3(0.0)), vec3(2.2));
	ALPHA = alpha;
}
