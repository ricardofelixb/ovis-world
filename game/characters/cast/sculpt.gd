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
const GOLD = "e8b04a"
const CREAM = "f5f1e6"
const INK = "1b2140"
const COLORS = {
	&"bot": ["5b6cf0", "4553c9", "dde4ff"], &"crab": ["d97757", "b5593b", "2a1a14"],
	&"penguin": ["35425e", "2e3a52", "1b2130"], &"arch": ["3186ff", "2367ba", "14131f"],
	&"herald": ["2f3346", "22263a", CREAM],
}
static var library := {}
static var paint := ShaderMaterial.new()
var species: StringName
var coat: String
var shade: String
var eye: String
var parts := {}
var vertices := PackedVector3Array()
var normals := PackedVector3Array()
var colors := PackedColorArray()
var finishes := PackedVector2Array()
var indices := PackedInt32Array()

func build(id: StringName) -> Dictionary:
	if library.has(id):
		return library[id]
	paint.shader = preload("finish.gdshader")
	species = id
	coat = COLORS[id][0]
	shade = COLORS[id][1]
	eye = COLORS[id][2]
	_body()
	_head()
	_face()
	_arms()
	library[id] = parts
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
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, paint)
	parts[joint] = mesh
	vertices.clear()
	normals.clear()
	colors.clear()
	finishes.clear()
	indices.clear()

# A sphere swept over a box core gives a true constant-radius fillet. A zero
# fillet selects an ellipsoid instead, with inverse-transpose normals.
func _p(dye: String, x, y, z, w, h, d, bevel := 0, finish := VINYL, roll := 0, pitch := 0, yaw := 0) -> void:
	var radii := Vector3(w, h, d)
	var core := radii - Vector3.ONE * bevel if bevel else Vector3.ZERO
	var rotation := Basis.from_euler(Vector3(pitch, yaw, roll) * PI / 180)
	var pos := Vector3(x, y, z)
	var tone := Color(dye)
	var steps := 32 if radii.max_axis_index() >= 0 and max(w,h,d) >= 100 else (16 if max(w,h,d) > 15 else 8)
	var rings := steps / 2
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

func _body() -> void:
	var bird := species == &"penguin"
	var crab := species == &"crab"
	var soft := bird or species == &"herald"
	var cloth := FELT if soft else VINYL
	_p(coat, 0,168,0, 178,168,148, 0 if soft else 83, SEA if species == &"arch" else cloth)
	if bird:
		_p(CREAM, 0,160,48, 151,145,122, 0,FELT)
	else:
		_p(shade, 0,311,0, 162,36,134, 32,cloth)
		_p(GOLD if soft else coat, 0,312,1, 164,14,136, 13,METAL if soft else VINYL)
	for s in [-1,1]:
		if crab:
			for i in 2:
				_p(shade, s*(56+97*i),70,122-40*i, 39,57,88, 0,VINYL,-s*16,-19)
				_p(coat, s*(65+107*i),43,178-39*i, 36,39,54, 0,VINYL,s*13,18)
		else:
			var boot := "f2a33a" if bird else coat
			_p(shade, s*99,66,102, 64,65,84, 0,cloth)
			_p("d98023" if bird else shade, s*100,23,158, 71,23,75, 21,cloth,0,0,s*9)
			_p(boot, s*100,54,158, 72,43,79, 0 if soft else 36,cloth,0,0,s*9)
			if bird:
				for j in [-1,0,1]:
					_p(boot, s*105+j*37,42,212-abs(j)*11, 28,26,36)
			else:
				for j in range(-2,3):
					_p(CREAM, s*100+j*13,51,236-j*j*2, 4,2,2, 0,FELT,-9)
	if species == &"bot":
		_p("a2afff", 0,209,148, 79,54,13, 12,METAL)
		_p(INK, 0,209,155, 74,49,10, 10,GLASS)
		for s in [-1,1]:
			_p(eye, -27,210+s*11,166, 21,6,4, 4,LIGHT,-s*38)
		_p(eye, 22,190,166, 20,6,4, 4,LIGHT)
	elif species == &"arch":
		_p("eaf6ff", 0,210,150, 54,52,10, 10)
		for i in 3:
			_p(["fc413d","f5a83a","9bcb4e"][i], 0,242-i*12,161, 12+i*9,6,4, 4)
		for s in [-1,1]:
			_p(coat, s*24,193,161, 9,19,5, 5)
		_p(coat, 0,207,161, 30,7,5, 5)
	elif bird:
		_p("f2a33a", 93,199,149, 33,33,11, 0,METAL,0,0,26)
		_p(CREAM, 97,199,156, 21,21,8, 0,VINYL,0,0,26)
		_p(shade, 99,199,160, 13,13,6, 0,GLASS,0,0,26)
	else:
		for s in [-1,1]:
			_p("8c4a33" if crab else "755136", 60+s*46,265,146, 10,85,5, 5,FELT,s*37)
		_p(GOLD, 60,212,155, 14,20,8, 7,METAL)
		_p(CREAM if crab else GOLD, 60,172,158, 41,40,7, 7,VINYL if crab else METAL)
		for s in [-1,1]:
			_p(shade, 60+s*16,185,165, 22,4,3, 3,VINYL,s*32)
		_p(shade, 60,155,165, 25,3,3, 3)
	_join("Body")

func _head() -> void:
	match species:
		&"bot":
			_p(coat, 0,0,0, 243,168,167, 76)
			_p(shade, 0,0,117, 220,142,65, 63)
			_p("889bff", 0,0,130, 214,136,57, 56,METAL)
			_p(INK, 0,0,137, 206,128,56, 56,GLASS)
			for s in [-1,1]:
				_p(INK, s*241,0,0, 15,73,67, 14)
				_p(shade, s*255,0,0, 17,65,61, 17)
				_p("8e9cff", s*75,169,0, 58,18,45, 16)
				for j in range(-1,2):
					_p("a3edff", s*272,0,17*j, 3,23-abs(j)*7,4, 3,LIGHT,-0,14)
					_p("7fa6ff", s*143+13*j,-47,194, 4,9,3, 3,LIGHT,-18)
		&"crab":
			_p(coat, 0,-25,0, 264,182,177)
			for s in [-1,1]:
				_p(shade, s*104,111,39, 33,76,34, 0,VINYL,-s*15)
				_p(coat, s*114,159,47, 54,61,54)
				_p("ffbd91", s*114,169,60, 36,41,43)
				for j in range(3):
					_p("ffb18b", s*(155+j*21),-50+j%2*15,141-j*12, 8-j,7-j,6)
					_p(coat, s*(193-j*8),43-j*38,-63, 68,31,57, 0,VINYL,s*27)
		&"penguin":
			_p(coat, 0,-32,-4, 254,234,210, 0,HOOD)
			_p("4a5b80", 14,201,0, 21,53,25, 0,FELT,-32)
			_p(coat, -23,195,0, 19,38,25, 0,FELT,36)
			_p("f5a623", 0,-54,213, 40,20,40)
			for s in [-1,1]:
				_p("f49aa8", s*135,-52,171, 29,13,6, 0,FELT,0,0,s*26)
		&"arch":
			_p(coat, 0,0,0, 249,189,176, 69,SUNSET)
			for s in [-1,1]:
				_p("ef6a7e", s*141,-58,176, 29,12,6)
				for j in 2:
					_p("ffa4ac", s*141+j*12-6,-58,182, 2,6,2, 0,VINYL,-22)
		&"herald":
			_p(coat, 0,-21,0, 222,188,175, 113,FELT)
			_p(GOLD, 0,110,0, 231,133,188, 0,METAL)
			_p("b8862e", 0,98,0, 235,28,190, 27,METAL)
			_p(GOLD, 0,112,0, 237,22,192, 21,METAL)
			_p("f4cb6e", 0,135,0, 23,116,194, 0,METAL)
			_p(GOLD, 0,97,194, 24,24,7, 7,METAL,45)
			for s in [-1,1]:
				_p(GOLD, 218*s,63,2, 32,59,72, 0,METAL)
				for i in range(1,5):
					_p("ffe9a5", s*i*42,111,192, 5,5,4, 0,METAL)
	_join("Head")
	if species == &"herald":
		for s in [-1,1]:
			for i in 4:
				_p(CREAM if i < 3 else "dcd6c9", s*(i*8-16),102-i*27,42-i*34, 22,115-i*15,30, 0,FELT,-s*7,-28-i*10)
			_p(GOLD, s*7,0,44, 18,38,38, 0,METAL)
			_p("ffdd8b", s*21,0,44, 9,22,22, 0,METAL)
			_join("Wing"+str(s))

func _face() -> void:
	var luminous := species in [&"herald", &"bot"]
	var glass := LIGHT if luminous else GLASS
	for s in [-1,1]:
		_p(eye, s*86,0,0, 31,46,19, 18 if species == &"bot" else 0,glass)
		_p("ffffff", s*86-8,15,17, 10,11,5, 0,LIGHT)
		_p("cdeaff", s*86+11,-9,17, 4,4,3, 0,LIGHT)
	_join("Eyes")
	for s in [-1,1]:
		for j in [-1,1]:
			_p(eye, s*86+16*j,4,9, 24,7,7, 7,glass,-j*29)
	_join("Joy")
	if species == &"penguin":
		_p("e0861c", 0,0,0, 33,14,33)
	else:
		_p(eye, 0,0,0, 26,12,7, 7 if luminous else 0,glass)
	_join("Jaw")

func _arms() -> void:
	var soft := species in [&"penguin", &"herald"]
	var finish := FELT if soft else VINYL
	_p(shade, 0,0,0, 43,43,75, 0,finish)
	_join("Sleeve")
	_p(coat, 0,0,0, 41,41,76, 0,finish)
	_p(GOLD if species == &"herald" else shade, 0,0,39, 39,39,14, 13,finish)
	_join("Cuff")
	for s in [-1,1]:
		match species:
			&"crab":
				_p(coat, 0,0,0, 62,45,48)
				_p(coat, s*39,33,2, 29,64,41, 0,VINYL,s*17)
				_p("ef906e", -s*39,23,10, 22,46,31, 0,VINYL,-s*23)
			&"penguin":
				_p(coat, 0,0,0, 52,45,83, 0,FELT)
				_p(shade, 0,-19,10, 42,26,68, 0,FELT)
			_:
				_p(coat, 0,0,0, 51,45,54, 31,finish)
				_p(shade, -s*43,10,-1, 24,28,32, 0,finish)
				for j in [-1,1]:
					_p(shade, j*14,-11,53, 2,16,2, 0,finish)
		_join("Hand"+str(s))
