shader_type spatial;

// Smoked oak scan, 1.7 m square, nine courses of one board each. UV is in metres.
uniform sampler2D boards : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D relief : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float metres = 1.0;
uniform vec3 tint : source_color = vec3(1.0);

const float TILE = 1.7;
const float COURSES = 9.0;
// Where each scanned board ends, as a fraction of the tile.
const float JOINTS[9] = {0.3948, 0.9649, 0.1354, 0.3732, 0.6929, 0.9164, 0.3705, 0.7056, 0.9134};

float hash(vec2 p) {
	vec3 q = fract(p.xyx * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float cloud(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	f *= f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
	           mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0)), f.x), f.y);
}

void fragment() {
	vec2 spot = UV * metres;
	vec2 p = spot / TILE;
	vec2 dx = dFdx(p);
	vec2 dy = dFdy(p);
	// Lay a random scanned board, either way round, in every slot so no pattern repeats.
	float course = floor(p.y * COURSES);
	float run = p.x + hash(vec2(course, 7.0));
	vec2 slot = vec2(floor(run), course);
	vec2 at = vec2(fract(run), fract(p.y * COURSES));
	int board = int(hash(slot + 19.0) * COURSES);
	float turn = hash(slot + 53.0) < 0.5 ? -1.0 : 1.0;
	at = (at - 0.5) * turn + 0.5;
	vec2 uv = vec2(at.x + JOINTS[board], (at.y + float(board)) / COURSES);
	vec4 wood = textureGrad(boards, uv, dx, dy);
	vec2 slope = textureGrad(relief, uv, dx, dy).rg * 2.0 - 1.0;
	// Foot traffic polishes some areas and dulls others.
	float wear = 0.65 * cloud(spot * 0.55) + 0.35 * cloud(spot * 2.3 + 11.0) - 0.5;
	ALBEDO = wood.rgb * tint * (0.87 + 0.26 * hash(slot + 91.0));
	ROUGHNESS = clamp(wood.a * 0.55 + 0.2 * wear, 0.05, 1.0);
	NORMAL_MAP = vec3(slope * turn * 0.5 + 0.5, 1.0);
}
