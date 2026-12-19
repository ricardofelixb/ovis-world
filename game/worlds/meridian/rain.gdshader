shader_type spatial;
render_mode unshaded, fog_disabled, depth_draw_never;

uniform sampler2D view_color : hint_screen_texture, repeat_disable, filter_linear;
uniform float rain;
uniform float glint;
uniform bool still;
uniform bool low_detail = false;
varying vec2 pane;
varying flat float roof;

void vertex() {
	vec3 p = (MODEL_MATRIX * vec4(VERTEX,1.)).xyz;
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
vec3 drops(vec2 p, float t, float moving) {
	vec2 grid = p * mix(vec2(21.), vec2(7.,1.4), moving);
	float lane = random3(vec2(floor(grid.x),1.)).x;
	grid.y += lane*57. + moving*(t*(.08+.29*lane) + .04*sin(t*4.+lane*21.));
	vec3 key = random3(floor(grid));
	vec2 q = fract(grid)-.5;
	q.x += .55*(key.x-.5) + moving*(.031*sin(p.y*52.+lane*55.)+.045*sin(p.y*19.));
	q.y += .58*(key.y-.5)*(1.-moving);
	float size = (.044+.15*key.y*key.y) * (1.-.46*moving);
	vec2 lens = q * vec2(1.,1.+3.*moving) / size;
	float d = length(lens);
	float aa = clamp(length(fwidth(p))*42., .055,.7);
	float bead = 1.-smoothstep(1.-aa,1.+aa,d);
	float film = moving * smoothstep(.0,.035,q.y) * (1.-smoothstep(.08,.49,q.y));
	film *= 1.-smoothstep(.13,.75,abs(lens.x));
	float wet = smoothstep(key.z,key.z+.14,rain*.91) * (1.-smoothstep(.39,.5,abs(q.y)));
	return vec3(lens*bead + vec2(lens.x*film*2.,0.), bead+.62*film) * wet;
}

void fragment() {
	float t = still ? 0. : TIME;
	vec2 p = pane * (1.-.35*roof);
	vec3 lens = drops(p,t,0.);
	if (!low_detail) {
		lens += drops(p*.55+2.,t,0.);
	}
	if (roof < .5) {
		lens += drops(p,t,1.);
		if (!low_detail && rain > .01) {
			lens += drops(p*1.6+4., t*.76,1.) * rain;
		}
	}
	vec3 scene = textureLod(view_color,SCREEN_UV-lens.xy*vec2(.003,.006),0.).rgb;
	float sparkle = smoothstep(.51,.87,dot(lens.xy,vec2(-.4,.92)));
	ALBEDO = scene*(.7-.22*roof) + glint * vec3(.51,.74,1.)*(.065+sparkle*.78);
	ALPHA = min(.92,lens.z);
}
