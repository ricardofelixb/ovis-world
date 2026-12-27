shader_type spatial;
render_mode unshaded, fog_disabled, depth_draw_never;

uniform sampler2D view_color : hint_screen_texture, repeat_disable, filter_linear;
uniform float rain;
uniform float glint;
uniform bool still;
uniform bool low_detail = false;
varying vec2 pane;
varying flat float roof;
varying vec3 world;

void vertex() {
	vec3 p = (MODEL_MATRIX * vec4(VERTEX,1.)).xyz;
	world = p;
	vec3 n = abs(MODEL_NORMAL_MATRIX * NORMAL);
	roof = step(.7,n.y);
	pane = roof > .5 ? p.xz : vec2(n.z > .7 ? p.x : p.z, p.y);
}

vec3 random3(vec2 cell) {
	vec3 a = fract(cell.xyx * vec3(.1031,.1030,.0973));
	a += dot(a, a.yxz + 33.33);
	return fract((a.xxy + a.yzz) * a.zyx);
}

// XY lens slope, Z coverage. Each moving bead leaves a winding, tapering film.
vec3 drops(vec2 p, float footprint, float t, bool moving) {
	vec2 grid = p * (moving ? vec2(7.,1.4) : vec2(21.));
	float lane = random3(vec2(floor(grid.x),1.)).x;
	float offset = lane*57.;
	if (moving) {
		offset += t*(.08+.29*lane) + .04*sin(t*4.+lane*21.);
	}
	grid.y += offset;
	vec3 key = random3(floor(grid));
	vec2 q = fract(grid)-.5;
	float size = .044+.15*key.y*key.y;
	if (moving) {
		q.x += .55*(key.x-.5) + (.031*sin(p.y*52.+lane*55.)+.045*sin(p.y*19.));
		size *= .54;
	} else {
		q += vec2(.55,.58)*(key.xy-.5);
	}
	vec2 lens = (moving ? q*vec2(1.,4.) : q) / size;
	float d = length(lens);
	float aa = clamp(footprint*42., .055,.7);
	float bead = 1.-smoothstep(1.-aa,1.+aa,d);
	float wet = smoothstep(key.z,key.z+.14,rain*.91) * (1.-smoothstep(.39,.5,abs(q.y)));
	if (!moving) {
		return vec3(lens*bead, bead) * wet;
	}
	float film = smoothstep(.0,.035,q.y) * (1.-smoothstep(.08,.49,q.y));
	film *= 1.-smoothstep(.13,.75,abs(lens.x));
	return vec3(lens*bead + vec2(lens.x*film*2.,0.), bead+.62*film) * wet;
}

void fragment() {
	// The garden canopy shelters the fixed panes alongside the sliding doors.
	if (abs(world.z + 7.) < .05 && world.x > -3.0 && world.x < 6.0 && roof < .5) discard;
	float t = still ? 0. : TIME;
	vec2 p = pane * (1.-.35*roof);
	float footprint = length(fwidth(p));
	vec3 lens = drops(p,footprint,t,false);
	if (!low_detail) {
		lens += drops(p*.55+2.,footprint*.55,t,false);
	}
	if (roof < .5) {
		lens += drops(p,footprint,t,true);
		if (!low_detail && rain > .01) {
			lens += drops(p*1.6+4.,footprint*1.6,t*.76,true) * rain;
		}
	}
	vec3 scene = textureLod(view_color,SCREEN_UV-lens.xy*vec2(.003,.006),0.).rgb;
	float sparkle = smoothstep(.51,.87,dot(lens.xy,vec2(-.4,.92)));
	ALBEDO = scene*(.7-.22*roof) + glint * vec3(.51,.74,1.)*(.065+sparkle*.78);
	ALPHA = min(.92,lens.z);
}
