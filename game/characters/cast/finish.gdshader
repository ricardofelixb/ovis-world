shader_type spatial;

// One surface per joint. COLOR is dye in sRGB; UV.x identifies the finish.
varying vec3 local;
void vertex() {
	local = VERTEX;
}

float fibre(vec3 p) {
	vec3 q = fract(floor(p) * vec3(.1031, .11369, .13787));
	q += dot(q, q.yzx + 19.19);
	return fract((q.x + q.y) * q.z) - .5;
}

void fragment() {
	vec3 dye = COLOR.rgb;
	int finish = int(UV.x + .5);
	ROUGHNESS = .37;
	if (finish == 4) {
		float t = clamp(.48 - local.y * 2.7 + local.x * .39, 0., 1.);
		dye = mix(vec3(1.,.36,.235), vec3(.97,.68,.23), smoothstep(.0,.36,t));
		dye = mix(dye, vec3(.55,.80,.31), smoothstep(.32,.65,t));
		dye = mix(dye, vec3(.27,.74,.65), smoothstep(.55,.9,t));
		dye = mix(dye, vec3(.19,.53,1.), smoothstep(.8,1.08,t));
	} else if (finish == 5) {
		dye = mix(vec3(.32,.75,.55), dye, smoothstep(.03,.34,local.y));
	} else if (finish == 6) {
		// Continuous heart-shaped bib on the penguin's hood.
		vec3 p = local;
		float mask = length(p.xy - vec2(sign(p.x)*.083, -.012)) - .111;
		mask = min(mask, length((p.xy+vec2(0.,.108))*vec2(.94,1.1))-.154);
		float front = step(.035,p.z);
		dye = mix(dye, vec3(.97,.955,.925), (1.-smoothstep(-.002,.002,mask))*front);
		float stitch = sin(atan(p.y+.035, abs(p.x)-.08)*42.);
		dye = mix(dye, vec3(.76,.69,.57), front * (1.-smoothstep(.001,.002,abs(mask+.008))) * smoothstep(-.3,.2,stitch));
	}
	if (finish == 3 || finish == 6) {
		float grain = fibre(local * 850.) + .6 * fibre(local * 1600.);
		float detail = 1. - smoothstep(.0008, .003, length(fwidth(local)));
		dye *= 1. + .21 * grain * detail;
		ROUGHNESS = .88;
		RIM = .34;
		RIM_TINT = .68;
	} else if (finish == 1) {
		METALLIC = .64;
		ROUGHNESS = .26;
	} else if (finish == 7 || finish == 8) {
		ROUGHNESS = .23;
		CLEARCOAT = .38;
		if (finish == 8) {
			vec3 iris = dye.r > dye.b ? vec3(.65,.31,.13) : vec3(.14,.42,.68);
			dye = mix(dye, iris, smoothstep(.013,.042,-local.y));
		}
	} else if (finish == 9) {
		vec3 edge = dye.r > dye.b ? vec3(.89,.52,.15) : vec3(.12,.55,1.);
		dye = mix(edge, dye, smoothstep(-.007,.021,local.z)) * .82;
		EMISSION = dye * .37;
	}
	ALBEDO = pow((dye + .055) / 1.055, vec3(2.4));
	if (finish == 2) {
		EMISSION = ALBEDO * .86;
	}
}
