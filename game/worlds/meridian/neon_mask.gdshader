shader_type canvas_item;
render_mode unshaded, blend_disabled;

// Bake all four layers on rename. The 3D pass only samples one texture.
uniform sampler2D lettering : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform float radius;

// Leave a small break in the underline where a descender crosses it.
float tubes(vec2 uv, float lod, float gap) {
	vec2 ink = textureLod(lettering, uv, lod).rg;
	return ink.r + ink.g * (1.0 - gap);
}

void fragment() {
	float lod = log2(radius);
	vec2 shadow_uv = SCREEN_UV - vec2(0.45, 2.65) * radius * SCREEN_PIXEL_SIZE;
	float gap = smoothstep(0.04, 0.13, textureLod(lettering, SCREEN_UV, lod - 0.65).r);
	float core = tubes(SCREEN_UV, lod - 2.3, gap);
	COLOR = vec4(smoothstep(0.48, 0.74, core),
		tubes(SCREEN_UV, lod - 1.7, gap),
		tubes(SCREEN_UV, lod + 0.35, gap),
		tubes(shadow_uv, lod - 1.45, gap));
	// Feather any spill from wide, slanted capitals before the edge of the quad.
	vec2 edge = min(SCREEN_UV, 1.0 - SCREEN_UV);
	COLOR *= smoothstep(0.0, 0.025, min(edge.x, edge.y));
}
