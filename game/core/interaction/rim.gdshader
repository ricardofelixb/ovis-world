shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never;

void fragment() {
	ALBEDO = vec3(1.0, 0.42, 0.12);
	ALPHA = 0.15 * pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.0);
}
