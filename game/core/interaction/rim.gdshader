shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never;
uniform vec3 tint : source_color = vec3(1.0, 0.42, 0.12);
uniform float strength = 0.15;

void fragment() {
	ALBEDO = tint;
	ALPHA = strength * pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.0);
}
