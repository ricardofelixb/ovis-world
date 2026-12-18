shader_type spatial;
render_mode diffuse_burley;

uniform sampler2D yarn : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D loops : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D orm : filter_linear_mipmap_anisotropic;

void fragment() {
	vec4 dye = texture(yarn, UV);
	vec3 weave = texture(orm, UV).rgb;
	ALBEDO = COLOR.rgb * dye.rgb;
	NORMAL_MAP = texture(loops, UV).rgb;
	NORMAL_MAP_DEPTH = 1.36;
	AO = weave.r;
	ROUGHNESS = weave.g;
	METALLIC = weave.b;
	SPECULAR = 0.19;
	RIM = 0.39 * dye.a;
	RIM_TINT = 0.65;
}
