shader_type spatial;
render_mode unshaded, depth_draw_never;

uniform sampler2D mask : filter_linear, repeat_disable;
uniform vec3 tint : source_color;

void fragment() {
	vec4 layers = texture(mask, UV);
	// Keep the halo saturated under Meridian's AgX highlight compression.
	vec3 neon = tint * 1.22 - 0.17;
	float glow = layers.g * 2.7 + layers.b * 0.45;
	float opacity = min(1.0, layers.r + glow * 1.6 + layers.a * 1.7);
	ALBEDO = (vec3(1.85) * layers.r + neon * glow) / max(opacity, 0.001);
	ALPHA = opacity;
}
