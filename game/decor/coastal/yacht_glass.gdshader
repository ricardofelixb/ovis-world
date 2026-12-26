shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

// Luxury motor yacht & sailboat architectural marine glazing shader:
// - Daytime: sleek smoked marine dark glass reflecting Mediterranean sky & turquoise cove.
// - Dusk & Night: automatically ignites with warm golden-amber inhabited cabin glow (2700K-3000K),
//   subtle interior room-depth gradient, architectural mullion shading, deck cove strips, and
//   masthead anchor lights (driven live via cabin_glow / daylight from set_atmosphere!).

uniform float daylight = 1.0;
uniform float golden_hour = 0.0;
uniform float cabin_glow = 0.0;
uniform vec3 sky_tint : source_color = vec3(0.42, 0.68, 0.92);
uniform vec3 fog_color : source_color = vec3(0.76, 0.85, 0.94);

varying vec3 v_world_pos;
varying vec4 v_vcol;

float hash21(vec2 p) {
	vec3 q = fract(p.xyx * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

void vertex() {
	v_vcol = COLOR;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// Sleek dark smoked marine glass base (rich obsidian-navy reflection by day, never flat grey!)
	vec3 glass_base = vec3(0.010, 0.020, 0.036);

	// Crisp sky reflection via Schlick Fresnel
	float ndotv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fresnel = 0.04 + 0.78 * pow(max(1.0 - ndotv, 1e-6), 4.2);
	vec3 refl_sky = mix(fog_color, sky_tint, 0.60) * (0.14 + 0.54 * daylight);

	// Warm inhabited luxury cabin glow at dusk & night!
	// COLOR.r < 0.30 marks cyan-aquamarine underwater hull transom & side LED light fixtures (glTF-safe RGB channel!).
	// COLOR.g = 1.0 on deck cove light strips & masthead anchor beacon for extra crisp warmth.
	float is_underwater_led = 1.0 - smoothstep(0.24, 0.44, v_vcol.r);
	float is_beacon = smoothstep(0.95, 0.995, v_vcol.g) * (1.0 - is_underwater_led);
	float room_var = 0.72 + 0.28 * sin(UV.x * 3.8 + v_vcol.b * 4.2);
	// Soft warm vertical gradient inside saloon windows (brighter ceiling downlights + warm floor bounce)
	float vert_glow = 0.64 + 0.36 * sin(clamp(UV.y, 0.0, 1.0) * PI);
	// Subtle dark architectural mullion hint so wide saloon panes feel multi-roomed
	float mullion = smoothstep(0.02, 0.07, abs(fract(UV.x * 1.15) - 0.5) * 2.0);
	float window_mask = mix(room_var * vert_glow * (0.38 + 0.62 * mullion), 1.45, is_beacon);

	float glow_strength = clamp(cabin_glow, 0.0, 1.0) * clamp(v_vcol.g, 0.35, 1.0);
	vec3 warm_core = vec3(1.0, 0.78, 0.42);
	vec3 warm_amber = vec3(1.0, 0.54, 0.18);
	vec3 cabin_col = mix(warm_amber, warm_core, clamp(window_mask * 0.75, 0.0, 1.0));
	vec3 underwater_col = vec3(0.06, 0.88, 1.0);
	vec3 emit_col = mix(cabin_col, underwater_col, is_underwater_led);
	// Warm golden-amber saloon windows + subtle crisp cyan underwater hull LEDs at dusk & night!
	float emit_power = mix(mix(2.45, 4.4, is_beacon) * window_mask, 4.2, is_underwater_led) * glow_strength;

	vec3 day_refl = refl_sky * fresnel * (0.48 + 0.52 * daylight) * (1.0 - glow_strength * 0.58);

	ALBEDO = max(mix(glass_base, mix(vec3(0.18, 0.10, 0.04), vec3(0.04, 0.24, 0.28), is_underwater_led), glow_strength * 0.45), vec3(0.0));
	EMISSION = max(day_refl + emit_col * emit_power, vec3(0.0));
	ROUGHNESS = mix(0.045, 0.14, glow_strength * 0.4);
	SPECULAR = 0.90;
	METALLIC = 0.16;
}
