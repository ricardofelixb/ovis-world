shader_type spatial;
render_mode unshaded, fog_disabled;

uniform float hour = 23.0;
uniform float rain : hint_range(0.0, 1.0);
uniform bool still;
uniform bool dim;
uniform float cloud;
uniform vec3 sun_direction;
uniform sampler2D heights : filter_linear, repeat_disable;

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
	dusk = 4. * daylight * (1. - daylight) * (1. - max(cloud,rain));
	busy = smoothstep(5.,8.,hour) * (1. - smoothstep(22.,25.,hour)) + .26 * (1. - smoothstep(0.,2.,hour));
	clock = still ? 0. : TIME;
	span = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	local = VERTEX * span;
	unit_normal = NORMAL;
	facing = normalize(mat3(MODEL_MATRIX) * NORMAL);
	if (kind < 2) {
		VERTEX.xz *= 1. - traits.z * (VERTEX.y + .5);
		VERTEX.y += (VERTEX.y + .5) * VERTEX.x * traits.w / span.y;
		local.y = VERTEX.y * span.y;
	} else if (kind == 7) {
		VERTEX.x += (mod(clock * 18. + 2270., 4320.) - 2160.) / span.x;
	} else if (kind == 8) {
		VERTEX.x += (mod(clock * 32. + 2300., 5760.) - 2880.) / span.x;
		if (still) { VERTEX.y -= 350.; }
	} else if (kind == 9 && VERTEX.y > 0.) {
		vec2 p = normalize((MODEL_MATRIX * vec4(VERTEX,1.)).xz) * 6. + traits.y * 26.;
		VERTEX.y = -.08 + .27 * traits.y + .52 * noise(p) + .17 * noise(p*3.) + .075 * noise(p*9.) + .04 * noise(p*28.);
	} else if (kind == 10) {
		VERTEX *= .81 + .49*hash(VERTEX.xz+VERTEX.y+traits.y);
	}
	world = (MODEL_MATRIX * vec4(VERTEX,1.)).xyz;
}

// Coordinates in architectural bays and floors. Filter the frame before it
// collapses into a pixel, then resolve whole windows into neighbourhoods.
float pane(float x, float width, float blur) {
	return 1. - smoothstep(width - blur, width + blur, abs(fract(x) - .5));
}

vec3 windows(vec2 uv, float key, float sun, float distance_m) {
	float id = key * 237. + floor(abs(unit_normal.x)+.5)*.23;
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
	float wall = .68 + .41 * fract(key * 7.);
	vec3 clad = mix(vec3(.17,.24,.31),vec3(.65,.59,.49),rib) * wall;
	if (hotel > .5) { clad = mix(vec3(.42,.28,.2),vec3(.77,.73,.64),smoothstep(.43,.63,key)); }
	vec3 air = mix(vec3(.21,.31,.39),vec3(.63,.77,.85),shine);
	float skyline = noise(vec2(uv.x*.038 + id, 1.));
	float reflection = smoothstep(skyline*153.,skyline*153.+9.,h) * .31 + stack*.07;
	air *= (.28 + reflection + .12 * room + .13 * row) * (1. + sun * .88);
	air += vec3(1.,.77,.52) * pow(sun,5.) * (.21 + reflection);
	vec3 tint = mix(vec3(.32,.84,.79),vec3(1.14,.96,.8),fract(id));
	air *= mix(tint,vec3(.49,.79,1.),1.-step(.3,key));
	air += vec3(1.25,.8,.43)*pow(sun,4.)*smoothstep(.68,.8,skyline)*shine;
	vec3 frame = clad * (.43 + 1.12*sun) * (.84 + stack*.22) * (.55 + .45*bars);
	vec3 surface = mix(frame, air, glass * (.8+.2*bars));
	surface *= (.44 + .56 * plant) * (.57 + .43 * smoothstep(0.,115.,h));
	vec3 night = surface * vec3(.15,.23,.33) + vec3(.019,.033,.055);
	night += vec3(.16,.072,.028)*exp(-h*.024) + vec3(.037,.09,.132)*shine*stack*glass;
	surface *= vec3(1.1,1.04,1.) * (.87+.26*shine);
	vec3 color = mix(night,surface,daylight) + dusk*air*vec3(.52,.18,.055);
	float late = smoothstep(18.,21.,hour) * (1. - smoothstep(22.,26.,hour)) + .5*(1.-smoothstep(0.,2.,hour));
	float life = .14 + .12*busy + .14*late + .21 * (fract(id*2.) - .5);
	float fade = .018*sin(clock*.16 + suite*94. + id);
	float on = smoothstep(.97,1.03,life + row*.22 + suite*.52 + room*.34 + fade);
	float shades = smoothstep(.02,.21,fract(bay.y) - .45*step(.72,room)*stack);
	float inside = (.62 + .38 * bars) * (.28 + .72 * shades) * (.65 + .5 * fract(bay.y));
	vec3 lamp = mix(vec3(1.,.53,.21),vec3(1.,.87,.64),fract(suite*5.));
	lamp = mix(lamp,vec3(.55,.81,1.),smoothstep(.27,.73,row*.45+fract(id*.57)*.49-hotel*.21));
	float blinds = fract(room*7.2);
	inside *= .51 + .49 * smoothstep(.08,.19,abs(fract(bay.x)-blinds));
	float lit = on * glass * inside * (.24 + blinds*1.33) * plant;
	lit = mix(lit,life*.21*(.55+row),smoothstep(1240.,2400.,distance_m));
	color += lamp * lit * (1.38 - daylight*1.18);
	// Stone piers, vertical fins or a projecting slab with a thin brass reveal.
	float edge = 1.-pane(bay.x*.5,.464,blur.x*.5);
	float reveal = smoothstep(.89,.99,fract(bay.y));
	if (rib > .5) {
		color = mix(color,frame*daylight+vec3(.29,.21,.13)*(.4+shine),edge);
	} else if (hotel > .5) {
		color += reveal * vec3(.14,.13,.12) * (1.-blur.y);
	} else if (key < .29) {
		color += vec3(.095,.16,.22) * edge * (.5+shine);
	}
	color += vec3(.84,.49,.22) * exp(-abs(h-4.)*.65) * (.13+.87*stack) * (1.-daylight);
	return color;
}

vec3 avenue() {
	float x = local.x + traits.y * 315.;
	float z = local.z;
	float curb = abs(z);
	float lamp = length(vec2(mod(x,27.)-13.5, (curb-9.)*1.6));
	float pool = .21 + .75*exp(-lamp*.22) + 2.1*exp(-lamp*1.8);
	float patch = hash(floor(local.xz * vec2(1.5,5.)));
	float wet = rain*(.4 + .6*patch);
	float lane = floor(curb / 3.);
	float t = x + sign(z)*clock*(lane < 1. ? 12. : 9.) + 13.*lane;
	float car = hash(vec2(floor(t/27.), lane + sign(z) + traits.y));
	float dx = mod(t,27.) - 6. - car * 12.;
	float dz = mod(curb,3.) - 1.5;
	float glow = exp(-abs(dz)*1.32) * exp(-abs(dx)*(.29-.17*wet));
	glow += exp(-abs(abs(dz)-.65)*4. - abs(dx)*1.8);
	float lane_mark = step(1.39,abs(dz)) * step(.57,fract(x*.16));
	float cars = step(car,.23+.56*busy)*step(curb,8.9);
	vec3 stream = z > 0. ? vec3(1.8,.34,.13) : vec3(1.7,1.53,1.2);
	float crossing = abs(mod(span.x > 4400. ? world.x : world.z,128.)-64.);
	float paint = step(abs(crossing-15.),1.7)*step(.53,fract(z*.8));
	vec3 street = vec3(.24,.26,.27) * (.7+.22*patch+.65*lane_mark + .82*paint);
	float roof = step(abs(dx),1.02) + .81 * step(1.65,abs(dx));
	vec3 paintwork = mix(vec3(.11,.16,.2),vec3(.7,.71,.72),fract(car*4.7));
	if (car < .085) { paintwork = vec3(.56,.18,.1); }
	float body = step(abs(dx),1.98+fract(car*7.)) * step(abs(dz),.92);
	street = mix(street,paintwork*(.24+.76*roof),body*cars*daylight);
	vec3 bulbs = vec3(1.,.54,.19) * pool * (.86+.6*wet) + stream * cars * glow;
	return street*(.4+.6*daylight) + bulbs*(1.-daylight*.97);
}

vec3 estuary() {
	float v = clamp((-world.z - 320.)/256.,0.,1.);
	vec2 p = world.xz * vec2(.34,2.3);
	float chop = noise(p+clock*.24) + .55*noise(p*2.-clock*.15) - .77;
	float bank = world.x * 588./(-world.z) + chop * (5.+22.*(1.-v));
	float strip = hash(vec2(floor(bank*.053),4.));
	float spark = pow(max(0.,1.-abs(fract(bank/27.)-.5)*2.),7.);
	vec3 lamps = mix(vec3(1.,.56,.23),vec3(.49,.77,1.),strip);
	vec3 reflection = (lamps*strip*strip*.64 + vec3(1.6,.83,.27)*spark) * pow(v,1.54) * (.68+chop);
	float bank_height = texture(heights,vec2(bank,-640.)/4096.+.5).r;
	float towers = smoothstep(.07,.12,bank_height - (1.-v)*.28 + chop*.08);
	vec3 water = mix(vec3(.017,.074,.113),vec3(.26,.41,.48),daylight);
	return water*(.93+chop*.25+v*.18-.49*towers) + reflection*(1.-daylight*.75);
}

void fragment() {
	int kind = int(traits.x);
	float key = traits.y;
	float d = length(world.xz);
	vec3 n = normalize(facing);
	vec3 light = normalize(vec3(sin(hour*.262),.34+daylight*.54,.68));
	if (length(sun_direction) > .5) { light = sun_direction; }
	float sun = max(0.,dot(n,light)) * (1.-max(cloud,rain)*.85);
	vec3 steel = mix(vec3(.047,.082,.12),vec3(.27,.29,.31),daylight) * (.58+key*.67+sun);
	steel += vec3(.21,.12,.046)*sun*key*daylight;
	vec3 col = steel;
	if (kind <= 1 && abs(n.y) < .5 && key <= 1.) {
		float across = abs(unit_normal.z) > .5 ? local.x : local.z;
		if (kind == 1) { across = atan(unit_normal.x,unit_normal.z)*span.x*.5; }
		col = windows(vec2(across,local.y + span.y*.5),key,sun,d);
	} else if (kind == 3 || (kind == 1 && key > 1.)) {
		col = mix(vec3(.49,.79,1.),vec3(1.,.66,.29),smoothstep(.34,.83,key)) * (1.5-.79*daylight);
		if (n.y > .5 && min(span.x,span.z) > 8.) { col = steel; }
	} else if (kind == 4 || kind == 8) {
		float pulse = dim ? .38 : still ? .85 : .32 + 1.65*pow(.5+.5*cos(clock*3.14159+key*8.),5.);
		col = vec3(1.4,.17,.078) * pulse;
	} else if (kind == 5 && n.y > .5) {
		col = avenue();
	} else if (kind == 6) {
		col = estuary();
	} else if (kind == 7) {
		col = vec3(.34,.4,.46) + vec3(1.23,1.,.71)*pane(local.x*.53,.36,.1)*step(abs(local.y),1.)*(1.-1.12*daylight);
		col += vec3(.65,.19,.04)*step(abs(local.y+1.3),.21);
	} else if (kind == 9) {
		vec2 slope = vec2(world.x + world.z,world.y)*.008;
		float crag = .42*noise(slope) + .19*noise(slope*3.);
		col = mix(vec3(.066,.103,.17),vec3(.28,.41,.49),daylight) * (.65+crag) + .04*key;
		float village = step(.945,hash(floor(slope*39.))) * smoothstep(.25,.46,crag);
		col += vec3(.88,.54,.26)*village*(1.-smoothstep(-50.,128.,world.y))*(1.-daylight);
	} else if (kind == 10) {
		float leaf = hash(floor(world.xz*2.+world.y));
		col = mix(vec3(.086,.12,.088),vec3(.13,.19,.1),daylight) * (.31+sun+key*.38+leaf*.73);
		col += vec3(.35,.17,.04)*(1.-daylight)*(1.-n.y)*key;
	} else if (kind == 2 && abs(n.y) < .5) {
		col *= .55 + .21*pane(local.y*2.,.38,.14) + .16*pane((local.x+local.z)*.44,.43,.09);
		if (span.y > 100.) { col += vec3(.24,.16,.09)*pane(local.z*.42,.1,.15); }
	} else if (n.y > .5) {
		float seam = step(.89,fract(local.x*.51));
		col *= .74 + .2*hash(floor(world.xz*1.3)) + .21*noise(world.xz*.15) - .13*seam;
		if (kind == 0) {
			float ao = length(max(abs(local.xz) - vec2(span.x*.28,8.5),vec2(0.)));
			col *= (.28+.57*smoothstep(0.,6.,ao))*(.74+.38*fract(key*13.));
		} else if (span.x > 4000.) {
			float rail = step(abs(abs(local.z)-.78),.14);
			col *= .46+.26*pane(local.x,.21,.18)+rail*1.4;
		} else if (span.x > 100.) {
			vec2 sidewalk = abs(local.xz);
			float edge = max(sidewalk.x,sidewalk.y);
			col *= .38 + .45*smoothstep(37.,50.,edge);
			col += vec3(.47,.26,.1)*exp(-abs(edge-52.)*.35)*(.26+noise(world.xz*.11))*(1.-daylight);
		} else if (abs(span.z-6.) < .01) {
			col *= vec3(.25,.43,.6) + .34*(1.-pane(local.x*.69,.46,.05)*pane(local.z*.49,.46,.05));
		} else if (span.z < 3.) {
			col *= .38+.55*smoothstep(.61,.9,length(local.xz));
		}
	}
	if (daylight > .01 && d < 1800.) {
		float shade = 0.;
		for (int i=1; i<=5; i++) {
			vec3 q = world + light * (float(i*i)*5.5 + 6.);
			float roof = texture(heights,q.xz/4096.+.5).r*450.;
			shade = max(shade, smoothstep(0.,14.,roof-q.y-160.));
		}
		col *= 1.-vec3(.53,.43,.32)*shade*daylight*(1.-rain*.72);
	}
	vec3 haze = mix(vec3(.13,.231,.355),vec3(.75,.816,.865),daylight) + dusk*vec3(.45,.088,-.096);
	float depth = d*(.00048+.00015*cloud+.00035*rain);
	float low = 1.-smoothstep(-150.,140.,world.y);
	haze += (1.-daylight)*vec3(.19,.067,.016)*low;
	float veil = 1.-exp(-depth*(.68+.64*low));
	veil += .25*daylight*smoothstep(650.,2100.,d)*(1.-veil);
	if (kind == 9) { veil = .51 + key*.21 + rain*.15 + .19*low; }
	col = mix(col,haze,veil);
	ALBEDO = pow(max(col,vec3(0.)),vec3(2.2));
}
