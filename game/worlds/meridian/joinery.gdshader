shader_type spatial;

uniform sampler2D walnut : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D pores : hint_normal, filter_linear_mipmap_anisotropic;
varying vec2 extent;
varying vec2 grain;
varying vec3 bay;
varying vec3 face;

void vertex() {
	// Face-centred metres, scaled by the veneer repeat. Leave the baked islands and collision hulls intact.
	extent = abs(UV);
	// Shift by the face's centre, so no two boards or doors share a figure.
	vec3 seat = VERTEX - TANGENT * UV.x - cross(NORMAL, TANGENT) * UV.y;
	float shift = dot(seat, vec3(1.0, 0.83, 0.71));
	grain = (UV + vec2(shift, shift * 0.7)) * vec2(0.5555556, 1.0733753);
	float depth = min(min(abs(VERTEX.x + 28.735), abs(VERTEX.x + 19.065)),
	                  min(abs(VERTEX.x + 17.935), abs(VERTEX.x - 16.425)));
	float center = VERTEX.x > 0.0 ? -1.32 : (VERTEX.x < -24.0 ? -1.16 : -0.56);
	bay = vec3(depth, VERTEX.y - 0.804, VERTEX.z - center);
	face = abs(NORMAL);
}

void fragment() {
	vec4 wood = texture(walnut, grain);
	vec2 fiber = texture(pores, grain).rg * 2.0 - 1.0;
	vec2 edge = extent - abs(UV);
	vec2 roundover = sign(UV) * (1.0 - smoothstep(vec2(0.0), vec2(0.005), edge));
	vec2 slope = 0.83 * roundover + 0.65 * fiber;
	NORMAL = normalize(NORMAL + slope.x * TANGENT + slope.y * BINORMAL);
	// Recess the backs and fade into the housed joints on either side of a bay.
	vec2 joint = abs(mod(bay.yz + vec2(0.243, 0.38), vec2(0.486, 0.76)) - vec2(0.243, 0.38));
	vec2 contact = (1.0 - smoothstep(vec2(0.016), vec2(0.097), joint)) * (1.0 - face.yz);
	float recess = smoothstep(0.01, 0.39, bay.x);
	float shade = 1.0 - 0.42 * recess;
	if (bay.y > -0.01) {
		shade *= 1.0 - (0.19 + 0.53 * recess) * max(contact.x, contact.y);
	}
	ALBEDO = wood.rgb * vec3(0.92, 0.94, 1.0) * shade;
	ROUGHNESS = clamp(wood.a + 0.09, 0.36, 0.78);
	SPECULAR = 0.32;
}
