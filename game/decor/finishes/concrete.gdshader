shader_type spatial;

// Board-formed concrete scan, 1.8 m square. UV is in metres, U along the form boards.
uniform sampler2D boards : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D relief : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

const float TILE = 1.8;
const float WIDTH = 0.122;
// Upper edge, height and end joint of each clean scanned board, as fractions of the tile.
const vec3 BOARDS[12] = {
	vec3(0.0562, 0.0686, 0.5120), vec3(0.1248, 0.0671, 0.1853), vec3(0.1919, 0.0681, 0.5183),
	vec3(0.2600, 0.0671, 0.6299), vec3(0.3271, 0.0699, 0.1865), vec3(0.3970, 0.0661, 0.8174),
	vec3(0.4631, 0.0682, 0.4700), vec3(0.5991, 0.0667, 0.2971), vec3(0.6658, 0.0681, 0.5811),
	vec3(0.7708, 0.0661, 0.7554), vec3(0.8369, 0.0681, 0.1887), vec3(0.9050, 0.0669, 0.3347)
};

float hash(vec2 p) {
	vec3 q = fract(p.xyx * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

void fragment() {
	vec2 dx = dFdx(UV / TILE);
	vec2 dy = dFdy(UV / TILE);
	// Lay a random scanned board, either way round, in every slot so no pattern repeats.
	float course = floor(UV.y / WIDTH);
	float run = UV.x / TILE + hash(vec2(course, 7.0));
	vec2 slot = vec2(floor(run), course);
	vec2 at = vec2(fract(run), fract(UV.y / WIDTH));
	vec3 board = BOARDS[int(hash(slot + 19.0) * 12.0)];
	float turn = hash(slot + 53.0) < 0.5 ? -1.0 : 1.0;
	at = (at - 0.5) * turn + 0.5;
	vec2 uv = vec2(at.x + board.z, board.x + at.y * board.y);
	vec4 cast = textureGrad(boards, uv, dx, dy);
	vec2 slope = textureGrad(relief, uv, dx, dy).rg * 2.0 - 1.0;
	ALBEDO = cast.rgb * (0.95 + 0.1 * hash(slot + 91.0));
	ROUGHNESS = cast.a;
	NORMAL_MAP = vec3(slope * turn * 0.5 + 0.5, 1.0);
}
