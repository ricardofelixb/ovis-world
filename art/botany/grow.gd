extends SceneTree
## Offline mesh bake. Dimensions in metres. Colour alpha selects a finish in botany.gdshader.

const UP := Vector3.UP
const CLAY := 0.0
const SOIL := 0.25
const BARK := 0.5
const OLIVE := 0.75
const MONSTERA := 1.0
var rng := RandomNumberGenerator.new()
var surface := SurfaceTool.new()
var count := 0


func _initialize() -> void:
	for species: String in ["olive", "monstera"]:
		rng.seed = 4107
		count = 0
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		var scale := 1.0 if species == "olive" else .73
		planter(scale, Color("c0ac90") if species == "olive" else Color("a57b60"))
		if species == "olive":
			olive()
		else:
			monstera()
		grit(scale)
		surface.generate_normals()
		surface.generate_tangents()
		surface.optimize_indices_for_cache()
		var importer := ImporterMesh.new()
		importer.add_surface(Mesh.PRIMITIVE_TRIANGLES, surface.commit_to_arrays(),
			[], {}, null, "", Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
		importer.generate_lods(deg_to_rad(25.0), deg_to_rad(60.0), [])
		var mesh := importer.get_mesh()
		print(species, ": ", mesh.surface_get_array_len(0), " vertices, ",
			mesh.surface_get_array_index_len(0) / 3, " triangles, ", mesh.get_aabb())
		if ResourceSaver.save(mesh, "res://decor/botany/%s.res" % species, ResourceSaver.FLAG_COMPRESS) != OK:
			quit(1)
			return
	quit()


func roll(low: float, high: float) -> float:
	return rng.randf_range(low, high)


func radial(angle: float) -> Vector3:
	return Vector3(cos(angle), 0, sin(angle))


func point(pos: Vector3, uv: Vector2, tint: Color, finish: float) -> void:
	surface.set_color(Color(tint, finish))
	surface.set_uv(uv)
	surface.add_vertex(pos)
	count += 1


# Connect the last vertex to its left and previous row neighbours.
func tile(stride: int, reverse: bool = false, collapsed_start: bool = false, collapsed_end: bool = false) -> void:
	var d := count - 1
	var a := d - stride - 1
	var b := d - stride
	var c := d - 1
	if not collapsed_start:
		for i: int in ([a, d, b] if reverse else [a, b, d]):
			surface.add_index(i)
	if not collapsed_end:
		for i: int in ([a, c, d] if reverse else [a, d, c]):
			surface.add_index(i)


func planter(scale: float, clay: Color) -> void:
	# Radius, height, occlusion along the turning, from recessed foot to inner wall.
	var profile: Array[Vector3] = [
		Vector3(0, .012, .32), Vector3(.123, .012, .38), Vector3(.128, 0, .4),
		Vector3(.15, 0, .47), Vector3(.154, .004, .65), Vector3(.155, .031, .74),
		Vector3(.16, .035, .52), Vector3(.187, .042, .76), Vector3(.2, .054, .94),
		Vector3(.208, .072, 1), Vector3(.219, .118, 1), Vector3(.241, .32, 1),
		Vector3(.244, .391, 1), Vector3(.244, .402, .99), Vector3(.242, .405, 1),
		Vector3(.229, .405, 1), Vector3(.226, .401, .87), Vector3(.224, .356, .52)]
	var arc := 0.0
	for row in profile.size():
		var p := profile[row]
		if row:
			var delta := p - profile[row - 1]
			arc += Vector2(delta.x, delta.y).length()
		for j in 97:
			var u := j / 96.0
			var r := p.x * (1 + .002 * sin(3 * TAU * u + p.y * 4))
			point((radial(TAU * u) * r + UP * p.y) * scale, Vector2(u, arc), clay * p.z, CLAY)
			if row and j:
				tile(97, false, row == 1)
	soil(scale)


func soil(scale: float) -> void:
	for row in 13:
		var r := .226 * (1.0 - row / 12.0)
		var first := 0.0
		for j in 73:
			var pos := radial(TAU * j / 72.0) * r
			pos.y = .362 + .015 * (1 - r / .226) + roll(-.004, .004)
			if not j:
				first = pos.y
			if j == 72 or row == 12:
				pos.y = first
			point(pos * scale, Vector2(pos.x, pos.z), Color("59402c") * roll(.52, 1.1), SOIL)
			if row and j:
				tile(73, false, false, row == 12)


func grit(scale: float) -> void:
	for i in 116:
		var r := sqrt(roll(.002,.046))
		var center := radial(roll(0, TAU)) * r + UP * (.376 - r * .066)
		var chip := Color("38261e").lerp(Color("b59f79"), pow(roll(0,1), 3))
		var size := roll(.003,.012)
		for row in 3:
			for j in 6:
				var radius := size * (0.0 if row == 2 else 1.0)
				var pos := center + radial(TAU * j / 5) * radius * (1 + .25 * sin(4 * (j % 5) + i))
				pos.y += size * (row * .57 - .5 + .19 * sin(7 * i + (j % 5)) if row < 2 else .64)
				point(pos * scale, Vector2(pos.x, pos.z), chip * (.52 + row * .27), SOIL)
				if row and j:
					tile(6, false, false, row == 2)


func smooth_stem(path: PackedVector3Array, base: float, tip: float, tint: Color, sides: int) -> void:
	var curve := PackedVector3Array()
	for i in path.size() - 1:
		for j in 4:
			curve.append(path[i].cubic_interpolate(path[i+1], path[maxi(i-1,0)],
				path[mini(i+2, path.size()-1)], j * .25))
	curve.append(path[-1])
	stem(curve, base, tip, tint, sides)


# Transport a cross-section along the branch so elbows don't flip the grain.
func stem(path: PackedVector3Array, base: float, tip: float, tint: Color, sides: int = 6) -> void:
	var across := Vector3.RIGHT
	var distance := 0.0
	for row in path.size():
		var axis := (path[mini(row + 1, path.size() - 1)] - path[maxi(0, row - 1)]).normalized()
		across = across.slide(axis).normalized()
		if row:
			distance += path[row].distance_to(path[row - 1])
		var t := float(row) / (path.size() - 1)
		var radius := lerpf(base, tip, t) * (1.0 + .065 * sin(18 * t) * sin(t * PI))
		for j in sides + 1:
			var u := float(j) / sides
			var angle := TAU * u
			var ridge := sin(5 * angle + distance * 8) * sin(angle * 3 - distance * 2)
			var offset := across.rotated(axis, -angle) * radius * (1 + ridge * .12)
			point(path[row] + offset, Vector2(u * base * TAU, distance), tint * (.8 + t * .18 + ridge * .14), BARK)
			if row and j:
				tile(sides + 1)


func olive() -> void:
	var wood := Color("806c58")
	var trunk := PackedVector3Array([Vector3(0,.35,0), Vector3(.01,.405,0), Vector3(.025,.5,-.01),
		Vector3(.015,.64,-.017), Vector3(-.024,.78,.008), Vector3(-.037,.92,.024),
		Vector3(-.015,1.055,.005), Vector3(.059,1.2,-.03), Vector3(.08,1.32,-.043),
		Vector3(.057,1.45,-.08), Vector3(.09,1.58,-.1)])
	smooth_stem(trunk, .045, .012, wood, 24)
	for i in 7:
		var out := radial(i * 2.4)
		var toe := out * roll(.08,.146) + UP * .348
		smooth_stem([trunk[2], trunk[1] + out * .029, toe.lerp(trunk[1], .46) + radial(i) * .012, toe], .025, .004, wood, 10)
	# Scaffold forks: open centre, a long low sweep and two unequal leaders.
	bough(trunk[5], Vector3(-.26,1.26,.09), Vector3(-.59,1.43,.13))
	bough(trunk[6], Vector3(-.16,1.37,-.21), Vector3(-.33,1.72,-.37))
	bough(trunk[7], Vector3(.34,1.38,.08), Vector3(.63,1.63,.15))
	bough(trunk[7], Vector3(.12,1.48,.34), Vector3(.01,1.63,.51))
	bough(trunk[8], Vector3(.29,1.53,-.28), Vector3(.43,1.83,-.41))
	bough(trunk[9], Vector3(-.2,1.64,.01), Vector3(-.39,1.91,.15))
	bough(trunk[10], Vector3(.23,1.75,.12), Vector3(.37,1.85,.24))
	bough(trunk[10], Vector3(.035,1.74,-.16), Vector3(-.1,1.965,-.08))
	bough(trunk[6], Vector3(.22,1.26,.12), Vector3(.36,1.35,.29))


func bough(start: Vector3, elbow: Vector3, end: Vector3) -> void:
	var path := PackedVector3Array([start])
	for i in range(1, 9):
		var t := i / 8.0
		path.append(start.bezier_interpolate(elbow, elbow.lerp(end,.32), end, t) + radial(i * 1.7) * .016)
	smooth_stem(path, .018, .0025, Color("856e59"), 10)
	for i in range(2, 9):
		var side := radial(2.4 * i + end.y * 12)
		var fork := (side * roll(.14,.29) + UP * roll(.06,.21)) * (1.42 - i * .1)
		var mid := path[i] + fork * .53 + (path[i] - path[i-1]) * .55
		var bud := mid + fork * .47
		stem([path[i], mid, bud], .005, .0017, Color("89724b"))
		for j in 4:
			var origin := mid.lerp(bud, j / 3.0)
			var direction := radial(j * 2.4 + i) * roll(.08,.18) + fork * .33 + UP * roll(-.07,.13)
			sprig(origin, direction)


func sprig(origin: Vector3, direction: Vector3) -> void:
	var path := PackedVector3Array([origin])
	var phase := roll(0, TAU)
	for i in range(1, 7):
		var t := i / 6.0
		var pos := origin + direction * t + UP * (.06 * t * t) + radial(phase + i) * .006
		path.append(pos)
		var axis := (pos - path[i-1]).normalized()
		for sign_x: float in [-1.0, 1.0]:
			var side := radial(phase + i * 1.47).slide(axis).normalized() * sign_x
			var forward := (axis * roll(.35,1.5) + side + UP * roll(-.3,.6)).normalized()
			olive_leaf(pos, forward, t)
	stem(path, .0018, .0006, Color("9b904e"), 4)


func olive_leaf(pos: Vector3, forward: Vector3, growth: float) -> void:
	var width := UP.cross(forward).normalized().rotated(forward, roll(-1.1, 1.1))
	var normal := forward.cross(width)
	var length := roll(.072, .128) * (1.11 - .32 * growth)
	var bend := roll(-.27, .21)
	var green := Color("324532").lerp(Color("92a456"), roll(.0, .61) + .33 * growth)
	for row in 5:
		var v := row * .25
		var center := pos + length * (forward * v + normal * bend * v * v)
		var tint := green * (.72 + v * .36)
		var tip := row == 0 or row == 4
		for x in range(-1, 2):
			var span := length * (.125 if row == 2 else .091)
			var lift := normal * (absf(x) * .22 + x * (v - .5) * .73)
			var offset := (width * x + lift) * span
			point(center if tip else center + offset, Vector2(0 if tip else x, v), tint, OLIVE)
			if row and x > -1:
				tile(3, false, row == 1, row == 4)


func monstera() -> void:
	# Azimuth, petiole reach, joint height, blade length, pitch, roll, maturity.
	frond(108, .12, 1.092, .44, 41, -23, 6)
	frond(211, .27, .93, .42, 23, 32, 5)
	frond(12, .25, .9, .41, 22, 17, 5)
	frond(297, .26, .84, .39, 26, 15, 6)
	frond(148, .29, .76, .38, 29, -21, 4)
	frond(68, .27, .69, .36, 35, 17, 5)
	frond(248, .23, .6, .32, 38, -11, 4)
	frond(348, .3, .55, .32, 52, 17, 3)
	frond(191, .27, .49, .28, 48, -12, 3)
	frond(123, .235, .46, .26, 45, -9, 1)
	frond(37, .16, .51, .21, 10, -28, 0)
	frond(316, .11, .97, .28, -26, -37, 2)


func frond(azimuth: float, reach: float, height: float, length: float, pitch: float, bank: float, splits: int) -> void:
	var out := radial(deg_to_rad(azimuth))
	var side := UP.cross(out)
	var start := out * .039 + UP * .255
	var joint := out * reach + UP * height
	var path := PackedVector3Array()
	for i in 13:
		var t := i / 12.0
		var bend := start + UP * (height - .26) * .6 + side * .055
		path.append(start.bezier_interpolate(bend, joint - .08 * out + UP * .014, joint, t))
	var tint := Color("40532a").lerp(Color("899f41"), roll(.18,.8))
	stem(path, .014, .005, tint, 10)
	stem(path.slice(9), .006, .008, tint * 1.1, 10)
	stem(path.slice(0,6), .019, .009, Color("616439"), 10)
	var forward := out.rotated(side, deg_to_rad(pitch))
	var across := side.rotated(forward, deg_to_rad(bank))
	blade(joint, Basis(across, forward, forward.cross(across)), length, splits)


# The veins radiate from the spine. Offset the two halves separately so the gaps stagger.
func blade(joint: Vector3, frame: Basis, length: float, splits: int) -> void:
	var green := Color("123d2d").lerp(Color("477338"), roll(.08,.91))
	if splits <= 2:
		green = Color("739d3c")
	var curl := roll(.2,.48)
	var twist := roll(-.31,.31)
	for hand: int in [-1,1]:
		var breadth := roll(.455,.55)
		var phase := roll(-.4,.4)
		var first := rng.randi_range(2,3) if splits < 6 else 2
		var depth := 15
		var eye := false
		for row in 73:
			var rib := floori((row + 4) / 9.0)
			var offset := row - rib * 9
			if offset == -4:
				depth = rng.randi_range(4,9) if rib >= first and rib < first + splits else 15
				eye = splits >= 4 and depth >= 6 and rib in [2,3,4,5,6] and roll(0,1) > .15
			for col in 15:
				# Leave gaps between lobes, round the lips and pinch the ends of enclosed eyes.
				var cut := depth < 15 and col >= depth
				var hole := eye and col >= 2 and col <= 5
				var u := col / 14.0
				var v := row / 72.0
				if cut:
					var lip := exp(-absf(offset - .5) * .85)
					v += lip * (offset - .5) * (.063 * pow(u,4) - .009)
					u -= lip * pow(u, 5) * (.24 if offset > 0 else .12)
				if hole and absi(offset) <= 1:
					v -= offset * (.006 if col in [2,5] else -.003)
					if col == 2 or col == 5:
						u += (1 if col == 2 else -1) * (.021 if offset else -.008)
				v += phase * smoothstep(0,.5,u) * sin(PI * v) / 8
				var width := pow(maxf(0, sin(PI * v)), .55) * (1.52 - 1.12 * v)
				width *= .31 + .69 * smoothstep(-.05,.22,v)
				var x := hand * u * width * breadth * (1 - .63 * smoothstep(.84, 1, v))
				var heel := .43 * pow(1-v, 3) * (1.0 - exp(-45*v))
				var y := v + u * (.185 * sin(PI*v) - heel) + .025 * sin(PI * u) * sin(PI * v)
				y += .08 * smoothstep(.88,1,v)
				var z := -.29 * u * u + .18 * u + twist * hand * u * (v-.4)
				z += .013 * sin(row * TAU/9.0 - PI/2) * u + .027 * sin(v*41 + hand) * u*u
				z += .026 * sin(v*17 + phase*9) * u + .009 * sin(v*89) * pow(u,4)
				var relief := width * z - curl * y*y + .13 * y
				var pos := joint + length * (frame * Vector3(x, y, relief))
				point(pos, Vector2(hand * u, row / 9.0), green * (.77 + v * .26 + u * .09), MONSTERA)
				if row == 0 or col == 0 or (cut and col > depth and offset == 1):
					continue
				if not (hole and col > 2 and offset in [0,1]):
					tile(15, hand < 0, row == 1, row == 72)
