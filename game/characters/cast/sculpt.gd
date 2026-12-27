extends RefCounted

# Millimetres, half extents, rotations in degrees. Each joint gets a single indexed
# mesh, including trim and stitches. Only the first instance of a species builds it.
const VINYL = 0
const METAL = 1
const LIGHT = 2
const FELT = 3
const SUNSET = 4
const SEA = 5
const HOOD = 6
const GLASS = 7
const IRIS = 8
const DISPLAY = 9
const GOLD = "e8b04a"
const CREAM = "f5f1e6"
const INK = "1b2140"
const ICE = "52cdff"
const COLORS: Dictionary[StringName, Array] = {
	&"bot": ["5b6cf0", "4553c9", "dde4ff"], &"crab": ["dc7650", "c05f3a", "1f1512"],
	&"penguin": ["35425e", "2e3a52", "1b2130"], &"arch": ["3186ff", "2367ba", "14131f"],
	&"herald": ["2f3346", "22263a", CREAM], &"pi": ["f5fbff", "afc9e4", "ffffff"],
}
static var library: Dictionary[StringName, Dictionary] = {}
static var paint := ShaderMaterial.new()
var species: StringName
var coat: String
var shade: String
var eye: String
var parts: Dictionary[String, Mesh] = {}
var vertices := PackedVector3Array()
var normals := PackedVector3Array()
var colors := PackedColorArray()
var finishes := PackedVector2Array()
var indices := PackedInt32Array()
# Closed-mouth position of each jaw vertex. Empty for every other joint.
var closed := PackedVector3Array()

func build(id: StringName, walking := false) -> Dictionary[String, Mesh]:
	var key := StringName(str(id) + "_walking") if walking else id
	if library.has(key):
		return library[key]
	if not paint.shader:
		paint.shader = preload("finish.gdshader")
	species = id
	coat = COLORS[id][0]
	shade = COLORS[id][1]
	eye = COLORS[id][2]
	_body(walking)
	if not walking:
		_head()
		_face()
		_arms()
	library[key] = parts
	return parts

func _join(joint: String) -> void:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = finishes
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	var shapes: Array[Array] = []
	if closed.size():
		var shape := []
		shape.resize(Mesh.ARRAY_MAX)
		shape[Mesh.ARRAY_VERTEX] = closed
		shape[Mesh.ARRAY_NORMAL] = normals
		shapes.append(shape)
		mesh.blend_shape_mode = Mesh.BLEND_SHAPE_MODE_NORMALIZED
		mesh.add_blend_shape(&"Closed")
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, shapes)
	mesh.surface_set_material(0, paint)
	parts[joint] = mesh
	vertices.clear()
	normals.clear()
	colors.clear()
	finishes.clear()
	indices.clear()
	closed.clear()

# Curl the lips into a smile and draw the tongue back behind them. The jaw is
# nearly flat when closed, so cast.gd divides this weight by its height.
func _curl(lips: int) -> void:
	closed = vertices.duplicate()
	for i in closed.size():
		var bend := vertices[i].x / .021
		closed[i] += Vector3(0, .012 * bend * bend - .004 + normals[i].y * .0025, 0) if i < lips else Vector3(0, 0, -.016)

# A sphere swept over a box core gives a true constant-radius fillet. A zero
# fillet selects an ellipsoid instead, with inverse-transpose normals.
func _p(dye: String, x: float, y: float, z: float, w: float, h: float, d: float,
		bevel := 0, finish := VINYL, roll := 0, pitch := 0, yaw := 0) -> void:
	var radii := Vector3(w, h, d)
	var core := radii - Vector3.ONE * bevel if bevel else Vector3.ZERO
	var rotation := Basis.from_euler(Vector3(pitch, yaw, roll) * PI / 180)
	var pos := Vector3(x, y, z)
	var tone := Color(dye)
	var span := maxf(w,maxf(h,d))
	var steps := 44 if span >= 145 else (24 if span > 27 else (16 if span > 8 else 8))
	var rings := steps >> 1
	for i in rings + 2:
		var lat := clampf((i - .5) / rings - .5, -.49999, .49999) * PI
		var row := vertices.size()
		for j in steps:
			var lon := TAU * (j + .5) / steps
			var n := Vector3(sin(lon) * cos(lat), sin(lat), cos(lon) * cos(lat))
			var v := n * (radii - core) + n.sign() * core
			vertices.append((pos + rotation * v) * .001)
			normals.append(rotation * (n / (radii - core)).normalized())
			colors.append(tone)
			finishes.append(Vector2(finish, 0))
			if i > 0:
				var a := row + j
				var b := row + (j + 1) % steps
				indices.append_array(PackedInt32Array([a-steps,a,b,b,b-steps,a-steps]))
		if bevel and (i == 0 or i == rings + 1):
			for j in range(1, steps - 1):
				var a := row + j
				indices.append_array(PackedInt32Array([row,a+1,a] if i else [row,a,a+1]))

func _body(walking: bool) -> void:
	var bird := species == &"penguin"
	if species == &"crab":
		_block_body(walking)
		return
	var soft := bird or species == &"herald"
	var cloth := FELT if soft else VINYL
	var bevel := 134 if species == &"pi" else 83
	_p(coat, 0,168,0, 178,168,148, 0 if soft else bevel, SEA if species == &"arch" else cloth)
	_p(shade, 0,323,0, 114,76,100, 0,cloth)
	if bird:
		_p(CREAM, 0,160,48, 151,145,122, 0,FELT)
		_p(shade, 0,75,-135, 70,45,66, 0,FELT,0,16)
	_badge(bird)
	if walking:
		_join("Body")
	_feet(bird, soft, cloth, walking)
	if not walking:
		_join("Body")

# Claude is one wide block on four stubby legs. The head is most of the block and
# this base tucks just inside it, so the seam stays shut when the head turns.
func _block_body(walking: bool) -> void:
	_p(coat, 0,235,-4, 226,105,150, 30)
	if walking:
		_join("Body")
	for s: int in [-1,1]:
		for x: int in [66,164]:
			_p(shade, s*x,85,28, 34,85,58, 12)
		if walking:
			_join("Foot" + str(s))
	if not walking:
		_join("Body")

func _feet(bird: bool, soft: bool, cloth: int, walking: bool) -> void:
	for s: int in [-1,1]:
		var boot := "f2a33a" if bird else coat
		_p(shade, s*99,66,102, 64,65,84, 0,cloth)
		_p("e58a22" if bird else shade, s*100,26,158, 68,26,73, 0 if soft else 21,cloth)
		_p(boot, s*100,54,158, 72,43,79, 0 if soft else 36, VINYL if bird else cloth)
		if bird:
			for j: int in [-1,0,1]:
				_p(boot, s*105+j*37,42,212-absi(j)*11, 28,26,36)
		else:
			for j in range(-3,4):
				_p("d5c7b0" if soft else "a2cfff", s*100+j*13,47,236-j*j*(1.42 if soft else 0.0), 4,2,2, 0,FELT,-9)
		if walking:
			_join("Foot" + str(s))

func _badge(bird: bool) -> void:
	if species == &"bot":
		_p("a2afff", 0,209,148, 79,54,13, 12,METAL)
		_p(INK, 0,209,155, 74,49,10, 10,GLASS)
		for s: int in [-1,1]:
			_p(eye, -27,210+s*11,166, 21,6,4, 4,LIGHT,-s*38)
		_p(eye, 22,190,166, 20,6,4, 4,LIGHT)
	elif species == &"pi":
		_p(shade, 0,198,145, 46,46,12, 0,METAL)
		_p(INK, 0,198,150, 39,39,10, 0,GLASS)
		for s: int in [-1,1]:
			_p(ICE, s*9,198,160, 12,21,12, 12,LIGHT,-s*42)
	elif species == &"arch":
		_p("eaf6ff", 0,210,150, 54,52,10, 10)
		const STRIPES: Array[String] = ["fc413d","f5a83a","9bcb4e"]
		for i in STRIPES.size():
			_p(STRIPES[i], 0,242-i*12,161, 12+i*9,6,4, 4)
		for s: int in [-1,1]:
			_p(coat, s*24,193,161, 9,19,5, 5)
		_p(coat, 0,207,161, 30,7,5, 5)
	elif bird:
		_p("f2a33a", 93,199,149, 33,33,11, 0,METAL,0,0,26)
		_p(CREAM, 97,199,156, 21,21,8, 0,VINYL,0,0,26)
		_p(shade, 99,199,160, 13,13,6, 0,GLASS,0,0,26)
	else:
		_p(shade, 0,285,0, 144,38,119, 0,FELT)
		for s: int in [-1,1]:
			_p("755136", s*44,254,118, 12,86,6, 6,FELT,-s*32,-36)
			for j in range(1,6):
				_p("ebb876", s*j*10,198+j*13,165-j*9, 2,5,2, 0,FELT,-s*32)
		_p(GOLD, 0,212,155, 14,20,8, 7,METAL)
		_p(GOLD, 0,170,155, 48,38,10, 9,METAL)
		for s: int in [-1,1]:
			_p(shade, s*18,181,165, 23,4,3, 3,VINYL,s*32)
		_p(shade, 0,151,165, 28,3,3, 3)

func _pi_hood() -> void:
	# Taper the hood and visor together from broad cheeks to a domed crown.
	const TAPER := .85
	_p(coat, 0,31,0, 219,193,177, 171)
	_p(INK, 0,31,75, 173,154,125, 125,GLASS)
	for i in vertices.size():
		var v := vertices[i]
		var width := 1.0 - TAPER * v.y
		vertices[i].x *= width
		# Inverse transpose keeps the glass highlights on the tilted surface.
		var n := normals[i]
		n.x /= width
		n.y += TAPER * v.x * n.x
		normals[i] = n.normalized()

func _head() -> void:
	match species:
		&"pi":
			_pi_hood()
			for s: int in [-1,1]:
				_p("53698d", s*220,0,0, 25,77,75)
				_p(shade, s*232,0,0, 30,74,72, 0,METAL)
				_p(coat, s*239,0,0, 35,72,70)
				_p(shade, s*271,0,0, 5,32,30)
				_p(ICE, s*275,0,0, 3,19,18, 0,LIGHT)
			# Tilt the strokes of π along the forehead, above the moving eye joint.
			_p(ICE, 0,131,178, 46,8,8, 8,LIGHT,0,-34)
			_p(ICE, -20,102,193, 8,35,8, 8,LIGHT,-7,-23)
			_p(ICE, 17,102,193, 8,35,8, 8,LIGHT,0,-23)
			_p(ICE, 27,75,200, 16,8,8, 8,LIGHT)
			_p(ICE, 38,80,199, 8,13,8, 8,LIGHT,-24,-10)
		&"bot":
			_p(coat, 0,0,0, 243,168,167, 76)
			_p(shade, 0,0,117, 220,142,65, 63)
			_p("889bff", 0,0,130, 214,136,57, 56,METAL)
			_p(INK, 0,0,137, 199,121,56, 43,GLASS)
			_p(shade, 0,-32,-164, 128,57,7, 7)
			_p(coat, 0,-32,-168, 124,53,5, 5)
			for j in range(-3,4):
				_p(INK, j*21,-32,-173, 5,29,3, 3,VINYL,17)
			for s: int in [-1,1]:
				_p("a2afff", s*104,-32,-173, 7,7,3, 0,METAL)
				_p(INK, s*241,0,0, 15,73,67, 14)
				_p(shade, s*255,0,0, 17,65,61, 17)
				_p("8e9cff", s*75,169,0, 58,18,45, 16)
				for j in range(-1,2):
					_p("a3edff", s*272,0,17*j, 3,23-absi(j)*7,4, 3,LIGHT,0,14)
					_p("7fa6ff", s*143+13*j,-47,194, 4,9,3, 3,LIGHT,-18)
		&"crab":
			_p(coat, 0,-22,0, 234,176,160, 32)
			for s: int in [-1,1]:
				_p("f2778a", s*160,-58,159, 27,13,4, 4)
		&"penguin":
			_p(coat, 0,-32,-4, 254,234,210, 0,HOOD)
			_p("4a5b80", 14,201,0, 21,53,25, 0,FELT,-32)
			_p(coat, -23,195,0, 19,38,25, 0,FELT,36)
			_p("f5a623", 0,-54,213, 40,20,40)
			for s: int in [-1,1]:
				_p("f49aa8", s*135,-52,171, 29,13,6, 0,FELT,0,0,s*26)
		&"arch":
			_p(coat, 0,0,0, 249,189,176, 69,SUNSET)
			for j in range(-2,3):
				_p("d9fff4", j*17,-110,-176, 4,4,2, 0,GLASS)
			for s: int in [-1,1]:
				_p("ef6a7e", s*141,-58,176, 29,12,6)
				for j in 2:
					_p("ffa4ac", s*141+j*12-6,-58,182, 2,6,2, 0,VINYL,-22)
		&"herald":
			_p(coat, 0,-21,0, 224,203,180, 0,FELT)
			_p(GOLD, 0,110,0, 231,133,188, 0,METAL)
			_p("b8862e", 0,98,0, 236,40,193, 0,METAL)
			_p(GOLD, 0,112,0, 240,38,197, 0,METAL)
			_p("f4cb6e", 0,135,0, 23,116,194, 0,METAL)
			_p(GOLD, 0,97,194, 24,24,7, 7,METAL,45)
			_p("753522", 0,96,200, 13,13,6, 5,GLASS,45)
			for s: int in [-1,1]:
				_p(GOLD, 209*s,63,2, 32,59,72, 0,METAL)
				for i in range(1,5):
					_p("ffe9a5", s*i*42,111,197*sqrt(1-pow(i*42./240,2)), 5,5,4, 0,METAL)
	_join("Head")
	if species == &"herald":
		for s: int in [-1,1]:
			for i in 4:
				_p(CREAM if i < 3 else "dcd6c9", s*13,95-i*26,22-i*32, 20,128-i*15,29, 0,FELT,-s*14,-17-i*11)
			_p(GOLD, s*7,0,44, 18,38,38, 0,METAL)
			_p("ffdd8b", s*21,0,44, 9,22,22, 0,METAL)
			_join("Wing"+str(s))

func _face() -> void:
	if species == &"crab":
		_block_face()
		return
	var luminous := species in [&"herald", &"bot", &"pi"]
	var glass := LIGHT if luminous else GLASS
	var spacing := 76 if species == &"pi" else 86
	for s: int in [-1,1]:
		if species == &"pi":
			_p(eye, s*spacing,0,0, 19,36,19, 19,LIGHT)
			continue
		_p(eye, s*spacing,0,0, 33,47,19, 18 if species == &"bot" else 0,DISPLAY if luminous else IRIS)
		_p("ffffff", s*86-8,15,17, 10,11,5, 0,LIGHT)
		_p("cdeaff", s*86+11,-9,17, 4,4,3, 0,LIGHT)
	_join("Eyes")
	for s: int in [-1,1]:
		for j: int in [-1,1]:
			_p(eye, s*spacing+16*j,4,9, 24,7,7, 7,glass,-j*29)
	_join("Joy")
	if species == &"penguin":
		_p("673523", 0,3,19, 30,10,29)
		_p("e0861c", 0,-4,24, 33,14,36)
	elif species == &"pi":
		for s: int in [-1,1]:
			_p(ICE, s*17,1,1, 12,5,5, 5,LIGHT,s*24,24)
		_p(ICE, 0,-2,0, 15,5,5, 5,LIGHT,0,24)
		_join("Smile")
		_p(ICE, 0,0,0, 18,17,7, 0,LIGHT,0,24)
		_curl(vertices.size())
	else:
		for s: int in [-1,1]:
			_p(eye, s*12,2,0, 16,6,6, 6,glass,s*18)
		_p(eye, 0,-2,0, 19,6,6, 0,glass)
		_join("Smile")
		if species == &"bot":
			for i in range(-2,3):
				_p(eye, i*14,0,0, 4,23-absi(i)*8,4, 4,LIGHT)
		else:
			_p(eye, 0,0,0, 20,21,7, 0,glass)
			var lips := vertices.size()
			if not luminous:
				_p("ec8b81", 0,-10,5, 12,7,3)
			_curl(lips)
	_join("Jaw")

# Tall square pupils, a "> <" squint and a three-pixel smile.
func _block_face() -> void:
	for s: int in [-1,1]:
		_p(eye, s*98,4,0, 27,50,9, 8,GLASS)
		_p("ffffff", s*98-9,28,9, 9,12,3, 3,LIGHT)
	_join("Eyes")
	for s: int in [-1,1]:
		for j: int in [-1,1]:
			_p(eye, s*98,6+j*15,3, 34,9,7, 5,GLASS,-s*j*28)
	_join("Joy")
	for s: int in [-1,1]:
		_p(eye, s*22,5,0, 8,8,5, 3,GLASS)
	_p(eye, 0,-5,0, 20,7,5, 3,GLASS)
	_join("Smile")
	_p(eye, 0,0,0, 21,20,6, 6,GLASS)
	var bar := vertices.size()
	# Corner pixels hide inside the open mouth and stand up as it closes.
	for s: int in [-1,1]:
		_p(eye, s*15,0,0, 6,6,5, 3,GLASS)
	var lips := vertices.size()
	_p("ec8b81", 0,-10,4, 13,7,3, 3)
	_curl(lips)
	for i in lips:
		var lift := .001 if i < bar else .009
		closed[i].y = vertices[i].y * (1.15 if i < bar else 2.0) + lift - .004
		if i < bar:
			closed[i].x *= .95
	_join("Jaw")

func _arms() -> void:
	if species == &"crab":
		_p(coat, 0,0,0, 38,38,75, 12)
		_join("Sleeve")
		_p(coat, 0,0,0, 38,38,76, 12)
		_join("Cuff")
		for s: int in [-1,1]:
			_p(coat, 0,0,0, 44,48,50, 14)
			_join("Hand"+str(s))
		return
	var soft := species in [&"penguin", &"herald"]
	var finish := FELT if soft else VINYL
	_p(shade, 0,0,0, 43,43,75, 0,finish)
	_join("Sleeve")
	_p(coat, 0,0,0, 41,41,76, 0,finish)
	_p(GOLD if species == &"herald" else shade, 0,0,24, 44,44,12, 0,METAL if species == &"herald" else finish)
	_join("Cuff")
	for s: int in [-1,1]:
		match species:
			&"penguin":
				_p(coat, 0,0,0, 55,45,85, 0,FELT)
				_p(shade, 0,-14,10, 47,31,71, 0,FELT)
			_:
				_p(coat, 0,0,0, 51,45,54, 31,finish)
				_p(shade, -s*43,10,-1, 24,28,32, 0,finish)
				for j: int in [-1,1]:
					_p(shade, j*14,-11,53, 2,16,2, 0,finish)
		_join("Hand"+str(s))
