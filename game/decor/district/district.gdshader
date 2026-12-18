shader_type spatial;
render_mode unshaded, fog_disabled;

uniform float hour = 23.0;
uniform float rain : hint_range(0.0, 1.0);
uniform bool still;

varying flat vec4 traits;
varying flat vec3 span;
varying vec3 local;
varying vec3 world;
varying vec3 facing;
varying vec3 unit_normal;
varying flat float daylight;
varying flat float dusk;
varying flat float busy;
varying flat float clock;

float hash(vec2 p) {
	vec3 a = fract(p.xyx * vec3(.1031,.1030,.0973));
	a += dot(a, a.yzx + 33.33);
	return fract((a.x + a.y) * a.z);
}

float noise(vec2 p) {
	vec2 i = floor(p), t = smoothstep(0.,1.,fract(p));
	return mix(mix(hash(i),hash(i+vec2(1,0)),t.x),mix(hash(i+vec2(0,1)),hash(i+1.),t.x),t.y);
}

void vertex() {
	traits = INSTANCE_CUSTOM;
	int kind = int(traits.x);
	float noon = 12. - abs(hour - 12.);
	daylight = smoothstep(4.7,7.8,noon);
	dusk = 4. * daylight * (1. - daylight) * (1. - rain);
	busy = smoothstep(5.,8.,hour) * (1. - smoothstep(22.,25.,hour)) + .26 * (1. - smoothstep(0.,2.,hour));
	clock = still ? 0. : TIME;
	span = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	local = VERTEX * span;
	unit_normal = NORMAL;
	facing = normalize(mat3(MODEL_MATRIX) * NORMAL);
	if (kind < 2) {
		VERTEX.xz *= 1. - traits.z * (VERTEX.y + .5);
		VERTEX.y += (VERTEX.y + .5) * VERTEX.x * traits.w / span.y;
	} else if (kind == 7) {
		VERTEX.x += (mod(clock * 18. + 2140., 4320.) - 2160.) / span.x;
	} else if (kind == 8) {
		VERTEX.x += (mod(clock * 32. + 2300., 5760.) - 2880.) / span.x;
	} else if (kind == 9 && VERTEX.y > 0.) {
		vec2 p = normalize((MODEL_MATRIX * vec4(VERTEX,1.)).xz) * 6. + traits.y * 26.;
		VERTEX.y = -.1 + .28 * traits.y + .38 * noise(p) + .16 * noise(p*3.) + .07 * noise(p*9.) + .025 * noise(p*28.);
	}
	world = (MODEL_MATRIX * vec4(VERTEX,1.)).xyz;
}

// Coordinates in architectural bays and floors. Filter the frame before it
// collapses into a pixel, then resolve whole windows into neighbourhoods.
float pane(float x, float width, float blur) {
	return 1. - smoothstep(width - blur, width + blur, abs(fract(x) - .5));
}

vec3 windows(vec2 uv, float key, float sun, float distance_m) {
	float id = key * 237.;
	float hotel = step(.42,key) * step(key,.67);
	float rib = step(.69,key);
	vec2 pitch = vec2(mix(2.1,3.85,fract(id)) + hotel, 3.25 + fract(id*5.2));
	vec2 bay = uv / pitch;
	vec2 blur = clamp(fwidth(bay) * .48, .006, .49);
	vec2 cell = floor(bay);
	float floor_id = cell.y + id;
	float row = hash(vec2(floor_id,id));
	float stack = hash(vec2(cell.x,id));
	float room = hash(cell + id);
	float suite = hash(vec2(floor((cell.x + floor(row*4.)) / (5. - 3.*hotel)),floor_id));
	float glass = pane(bay.x,.466 - .11*rib - .07*hotel,blur.x) * pane(bay.y,.41 - .13*hotel - .09*key,blur.y);
	float bars = pane(bay.x*3.,.47,blur.x);
	float plant = step(1.5, mod(cell.y + floor(id), 11. + floor(9.*key)));
	float h = world.y + 160.;
	float shine = smoothstep(20.,260.,h);
	float wall = .4 + .55 * fract(key * 7.);
	vec3 clad = mix(vec3(.34,.42,.48),vec3(.68,.61,.51),key) * wall;
	vec3 air = mix(vec3(.21,.31,.39),vec3(.63,.77,.85),shine);
	float reflection = noise(vec2(uv.x*.044 + id, floor(h*.015))) * .24 + stack*.11;
	air *= (.41 + reflection + .18 * room + .2 * row) * (1. + sun * .55);
	air += vec3(1.,.78,.56) * pow(sun,8.) * (.15 + reflection);
	vec3 frame = clad * (.52 + .68*sun) * (.84 + stack*.22) * (.55 + .45*bars);
	vec3 surface = mix(frame, air, glass * (.8+.2*bars));
	surface *= (.44 + .56 * plant) * (.57 + .43 * smoothstep(0.,115.,h));
	vec3 night = surface * vec3(.17,.24,.31) + vec3(.014,.024,.04);
	vec3 color = mix(night,surface,daylight) + dusk*air*vec3(.52,.18,.055);
	float late = smoothstep(18.,21.,hour) * (1. - smoothstep(22.,26.,hour)) + .5*(1.-smoothstep(0.,2.,hour));
	float life = .055 + .18*busy + .22*late + .19 * (fract(id*2.) - .5);
	float fade = .018*sin(clock*.16 + suite*94. + id);
	float on = smoothstep(.97,1.03,life + row*.32 + suite*.55 + room*.18 + fade);
	float shades = smoothstep(.02,.21,fract(bay.y) - .45*step(.72,room)*stack);
	float inside = (.62 + .38 * bars) * (.28 + .72 * shades) * (.65 + .5 * fract(bay.y));
	vec3 lamp = mix(vec3(1.,.69,.39),vec3(1.,.92,.76),suite);
	lamp = mix(lamp,vec3(.61,.84,1.),smoothstep(.43,.81,row*.45+fract(id*.57)*.68));
	float lit = on * glass * inside * (.23 + room*.74) * plant;
	lit = mix(lit,life*.19*(.55+row),smoothstep(1150.,2400.,distance_m));
	color += lamp * lit * (1.25 - daylight);
	return color;
}

vec3 avenue() {
	float x = local.x + traits.y * 315.;
	float z = local.z;
	float curb = abs(z);
	float lamp = length(vec2(mod(x,27.)-13.5, (curb-9.)*1.6));
	float pool = .12 + .46*exp(-lamp*.22) + 1.3*exp(-lamp*1.8);
	float patch = hash(floor(local.xz * vec2(1.5,5.)));
	float wet = rain*(.4 + .6*patch);
	float lane = floor(curb / 3.);
	float t = x + sign(z)*clock*(lane < 1. ? 12. : 9.) + 13.*lane;
	float car = hash(vec2(floor(t/27.), lane + sign(z) + traits.y));
	float dx = mod(t,27.) - 6. - car * 12.;
	float dz = mod(curb,3.) - 1.5;
	float glow = exp(-abs(dz)*1.45) * exp(-abs(dx)*(.32-.16*wet));
	float lane_mark = step(1.39,abs(dz)) * step(.57,fract(x*.16));
	float cars = step(car,.23+.56*busy)*step(curb,8.9);
	vec3 stream = z > 0. ? vec3(1.8,.34,.13) : vec3(1.7,1.53,1.2);
	vec3 street = vec3(.24,.26,.27) * (.7+.22*patch+.35*lane_mark);
	street += cars * vec3(.24,.22,.19) * step(abs(dx),2.) * step(abs(dz),1.);
	vec3 bulbs = vec3(1.,.56,.21) * pool * (1.+wet) + stream * cars * glow;
	return street*(.22+.78*daylight) + bulbs*(1.-daylight*.87);
}

vec3 estuary() {
	float v = clamp((-world.z - 320.)/256.,0.,1.);
	vec2 p = world.xz * vec2(.34,2.3);
	float chop = noise(p+clock*.24) + .55*noise(p*2.-clock*.15) - .77;
	float bank = world.x * 576./(-world.z) + chop * (5.+22.*(1.-v));
	float strip = hash(vec2(floor(bank*.053),4.));
	float spark = pow(max(0.,1.-abs(fract(bank/27.)-.5)*2.),7.);
	vec3 lamps = mix(vec3(1.,.56,.23),vec3(.49,.77,1.),strip);
	vec3 reflection = lamps * (strip*strip*.45+spark) * pow(v,2.) * (.68+chop);
	vec3 water = mix(vec3(.033,.096,.143),vec3(.23,.39,.47),daylight);
	return water*(.92+chop*.25+v*.18) + reflection*(1.-daylight*.69);
}

void fragment() {
	int kind = int(traits.x);
	float key = traits.y;
	float d = length(world.xz);
	vec3 n = normalize(facing);
	float sun = max(0.,dot(n,normalize(vec3(sin(hour*.262),.58,.52)))) * (1.-rain*.75);
	vec3 steel = mix(vec3(.047,.082,.12),vec3(.24,.3,.34),daylight) * (.58+key*.67+sun);
	vec3 col = steel;
	if (kind <= 1 && abs(n.y) < .5 && key <= 1.) {
		float across = abs(unit_normal.z) > .5 ? local.x : local.z;
		if (kind == 1) { across = atan(unit_normal.x,unit_normal.z)*span.x*.5; }
		col = windows(vec2(across,local.y + span.y*.5),key,sun,d);
	} else if (kind == 3 || (kind == 1 && key > 1.)) {
		col = mix(vec3(.45,.78,1.),vec3(1.,.68,.28),smoothstep(.34,.83,key)) * (1.14-.62*daylight);
	} else if (kind == 4 || kind == 8) {
		float pulse = still ? .85 : .32 + 1.65*pow(.5+.5*cos(clock*3.14159+key*8.),5.);
		col = vec3(1.4,.17,.078) * pulse;
	} else if (kind == 5 && n.y > .5) {
		col = avenue();
	} else if (kind == 6) {
		col = estuary();
	} else if (kind == 7) {
		col = vec3(.53,.58,.64) + vec3(.97,.85,.63)*pane(local.x*.53,.36,.1)*step(abs(local.y),1.);
	} else if (kind == 9) {
		col = mix(vec3(.041,.076,.12),vec3(.22,.32,.39),daylight) + .055*key;
	} else if (n.y > .5) {
		col *= .73 + .1*hash(floor(world.xz*1.3)) + .14*noise(world.xz*.15);
	}
	vec3 haze = mix(vec3(.135,.216,.309),vec3(.76,.82,.86),daylight) + dusk*vec3(.32,.088,-.032);
	float depth = d*(.00064+.00062*rain);
	float low = 1.-smoothstep(-160.,70.,world.y);
	haze += (1.-daylight)*vec3(.15,.045,.0)*low;
	float veil = 1.-exp(-depth*(.68+.83*low));
	if (kind == 9) { veil = .46 + key*.29 + rain*.16; }
	col = mix(col,haze,veil);
	ALBEDO = pow(max(col,vec3(0.)),vec3(2.2));
}
