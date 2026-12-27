extends "res://worlds/shared/joinery.gd"

# The extension meets the baked north rim at -7.69, capping its recessed step.
# Batch by finish, but keep the canopy separate for the office cutaway.
const TEAK := preload("res://decor/finishes/teak.tres")
const Jungle := preload("res://decor/jungle/jungle.gd")
const SHAKES := preload("res://decor/finishes/charred_wood.tres")
const JUTE := preload("res://decor/finishes/jute_rug.tres")
const BASALT := preload("res://decor/finishes/mossy_rock.tres")
const EAVE := 3.1
const NORTH := -13.0
const FERN_Z := -12.96
const PALM_X := 3.05

var _cane := preload("res://decor/finishes/rattan.tres").duplicate() as StandardMaterial3D
var _cloth := JUTE.duplicate() as StandardMaterial3D
var _cord := JUTE.duplicate() as StandardMaterial3D
var _bronze := BRASS.duplicate() as StandardMaterial3D
var _silk := StandardMaterial3D.new()


func build(world: Node3D, cushion: Vector3) -> void:
	_wall = StaticBody3D.new()
	_wall.name = "RiverDeck"
	_finishes()
	_platform()
	_railings()
	_planters()
	_pendant()
	_swing(cushion)
	_side_table()
	_finish(_wall)
	_canopy()
	world.add_child(_wall)


func _finishes() -> void:
	_cane.uv1_scale = Vector3(4, 1, 1)
	_cloth.vertex_color_use_as_albedo = true
	_cloth.uv1_scale = Vector3(1.7, 0.95, 1)
	_cord.albedo_color = Color("d99e5c")
	_cord.uv1_scale = Vector3(0.8, 6, 1)
	_bronze.albedo_color = Color("563b30")
	_silk.resource_name = "silk"
	_silk.albedo_color = Color("ffdb97")
	_silk.emission_enabled = true
	_silk.emission = Color("ffb858")
	_silk.emission_energy_multiplier = 3.0


func _finish(parent: Node3D) -> void:
	for material in _batch:
		var part := MeshInstance3D.new()
		var mesh := _batch[material].commit()
		part.mesh = veneer(mesh) if material == TEAK else mesh
		part.mesh.surface_set_material(0, material)
		part.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		# The small roof casts sun shadows but must not intercept the pavilion's moon fill.
		if parent != _wall:
			part.layers = Jungle.JUNGLE_LAYER
		parent.add_child(part)
	_batch.clear()


func _solid(at: Vector3, size: Vector3) -> void:
	var box := BoxShape3D.new()
	box.size = size
	var collision := CollisionShape3D.new()
	collision.shape = box
	collision.position = at
	_wall.add_child(collision)


func _platform() -> void:
	_box(TEAK, Vector3(0, -0.15, -10.16), Vector3(5.4, 0.2, 4.94))
	_solid(Vector3(0, -0.125, -10.16), Vector3(5.4, 0.25, 4.94))
	for i in 20:
		_box(TEAK, Vector3((i - 9.5) * 0.27, -0.025, -10.16), Vector3(0.265, 0.05, 4.94))
	for side: float in [-1, 1]:
		var x := side * 2.55
		_box(BRASS, Vector3(side * 2.215, 0, -10.1), Vector3(0.024, 0.006, 4.82))
		_box(TEAK, Vector3(x, -0.34, -10.12), Vector3(0.26, 0.3, 5.02))
		for z: float in [-8.05, -12.45]:
			_turn(BASALT, Vector3(x, -3.6, z), 0.37, 4.8, 0.25)
			_box(TEAK, Vector3(x, 1.39, z), Vector3(0.22, 5.68, 0.22))
			_solid(Vector3(x, 2.1, z), Vector3(0.22, 4.2, 0.22))
			for y: float in [0.08, 0.17, 0.84, 3.42, 3.49]:
				_box(BRASS, Vector3(x, y, z), Vector3(0.235, 0.08 if y == 0.08 else 0.025, 0.235))


func _railings() -> void:
	for side: float in [-1, 1]:
		var x := side * 2.55
		_box(TEAK, Vector3(x, 0.8, -9.95), Vector3(0.09, 0.065, 5.04))
		_box(TEAK, Vector3(x, 0.39, -10.2), Vector3(0.085, 0.78, 0.085))
		_solid(Vector3(x, 0.4, -9.95), Vector3(0.09, 0.8, 5.05))
		for y: float in [0.19, 0.38, 0.57, 0.7]:
			_box(_bronze, Vector3(x, y, -9.95), Vector3(0.012, 0.012, 5.05))
		_box(TEAK, Vector3(side * 1.42, 0.35, -12.45), Vector3(0.07, 0.7, 0.07))
	_box(TEAK, Vector3(0, 0.7, -12.45), Vector3(5.1, 0.055, 0.085))
	_solid(Vector3(0, 0.36, -12.45), Vector3(5.1, 0.72, 0.085))
	for y: float in [0.16, 0.32, 0.48, 0.6]:
		_box(_bronze, Vector3(0, y, -12.45), Vector3(5.1, 0.01, 0.01))


func _planters() -> void:
	for side: float in [-1, 1]:
		var basket := Vector3(side * 1.95, 0.48, FERN_Z)
		_turn(_cane, basket, 0.2, 0.34, 0.27)
		_turn(_bronze, basket + Vector3.UP * 0.17, 0.28, 0.03)
		_box(TEAK, basket + Vector3(0, -0.19, 0.17), Vector3(0.43, 0.06, 0.82))
		_box(TEAK, basket + Vector3(0, -0.33, 0.51), Vector3(0.075, 0.35, 0.075))
		var palm := Vector3(side * PALM_X, 0.22, -9.5)
		_box(TEAK, palm - Vector3(side * 0.23, 0.25, 0), Vector3(1.12, 0.12, 0.74))
		_turn(_cane, palm, 0.27, 0.43, 0.34)
		_turn(_bronze, palm + Vector3.UP * 0.21, 0.35, 0.04)


func _pendant() -> void:
	var lamp := Vector3(1.92, 2.31, -10.2)
	_turn(_bronze, lamp + Vector3.UP * 0.94, 0.012, 1.56)
	_turn(_silk, lamp, 0.114, 0.32)
	for sign_y: float in [-1, 1]:
		_turn(BRASS, lamp + Vector3.UP * sign_y * 0.18, 0.14, 0.045)
		_turn(_cord, lamp + Vector3.UP * sign_y * 0.115, 0.164, 0.016)
	for i in 16:
		_turn(_bronze, lamp + Vector3.RIGHT.rotated(Vector3.UP, i * TAU / 16) * 0.143, 0.009, 0.34)


static func plant(deck: Node, meshes: Dictionary[String, ArrayMesh]) -> void:
	for side: float in [-1, 1]:
		var fern := _plant(deck, meshes["TreeFern"], Vector3(side * 1.95, 0.63, FERN_Z))
		fern.rotation.y = side * PI / 2
		fern.scale = Vector3(0.26, 0.32, 0.32)
		var palm := _plant(deck, meshes["BananaPalm"], Vector3(side * PALM_X, 0.43, -9.5))
		palm.rotation.y = side * PI / 2
		palm.scale = Vector3(0.42, 0.42, 0.28)
		var vine := _plant(deck.get_node("RiverCanopy"), meshes["HangingVine"], Vector3(side * 2.48, 4.56, -12.89))
		vine.rotation.z = -side * atan(0.42)
		vine.scale = Vector3.ONE * (0.41 if side > 0 else 0.35)
		vine.layers = Jungle.JUNGLE_LAYER


static func _plant(parent: Node, mesh: Mesh, at: Vector3) -> MeshInstance3D:
	var plant := MeshInstance3D.new()
	plant.mesh = mesh
	plant.position = at
	plant.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
	parent.add_child(plant)
	return plant


func _canopy() -> void:
	var roof := Node3D.new()
	roof.name = "RiverCanopy"
	_wall.add_child(roof)
	_box(TEAK, Vector3(0, 4.1, -10.2), Vector3(5.32, 0.23, 0.19))
	_box(TEAK, Vector3(0, 5.57, -10.25), Vector3(0.19, 0.22, 5.56))
	for side: float in [-1, 1]:
		_box(TEAK, Vector3(side * 2.55, 4.27, -10.25), Vector3(0.25, 0.22, 5.4))
		_box(TEAK, Vector3(side * EAVE, 4.3, -10.25), Vector3(0.09, 0.24, 5.5))
		var pitch := Basis(Vector3.BACK, -side * atan(0.42))
		var center := Vector3(side * EAVE / 2, 4.98, -10.25)
		_pitched(SHAKES, center, Vector3(3.4, 0.105, 5.5), pitch)
		for i in 7:
			_pitched(WOOD, center + Vector3(0, -0.13, (i - 3) * 0.88), Vector3(3.36, 0.17, 0.16), pitch)
		for z: float in [-8.05, -12.45]:
			_pitched(WOOD, Vector3(side * 2.12, 4.16, z), Vector3(1.55, 0.135, 0.14), Basis(Vector3.BACK, -side * 0.92))
	_finish(roof)


func _pitched(finish: Material, at: Vector3, size: Vector3, pitch: Basis) -> void:
	var box := BoxMesh.new()
	box.size = size
	_append(finish, veneer(box), Transform3D(pitch, at))


# Joinery._add only handles yaw and primitive meshes.
func _append(finish: Material, mesh: Mesh, pose: Transform3D) -> void:
	if not _batch.has(finish):
		_batch[finish] = SurfaceTool.new()
	_batch[finish].append_from(mesh, 0, pose)


func _rope(a: Vector3, b: Vector3, radius: float) -> void:
	var braid := CylinderMesh.new()
	braid.top_radius = radius
	braid.bottom_radius = radius
	braid.height = a.distance_to(b)
	braid.radial_segments = 10
	braid.rings = 0
	var axis := Basis(Quaternion(Vector3.UP, a.direction_to(b)))
	_append(_cord, braid, Transform3D(axis, (a + b) * 0.5))


func _swing(c: Vector3) -> void:
	_solid(c + Vector3.UP * 0.13, Vector3(2.26, 0.69, 0.92))
	_box(TEAK, c + Vector3.DOWN * 0.17, Vector3(2.24, 0.105, 0.89))
	_box(_cane, c + Vector3(0, 0.105, 0.39), Vector3(2.06, 0.46, 0.065))
	_box(TEAK, c + Vector3(0, 0.33, 0.39), Vector3(2.18, 0.06, 0.082))
	for i in 5:
		var stave := c + Vector3((i - 2) * 0.52, 0.1, 0.42)
		_box(TEAK, stave, Vector3(0.038, 0.46, 0.05))
		for y: float in [-0.18, 0.18]:
			_box(BRASS, stave + Vector3.UP * y, Vector3(0.045, 0.023, 0.057))
	_pillow(c + Vector3(0, -0.02, -0.04), Vector3(2.04, 0.23, 0.82), Color("fff0cf"))
	_throw(c + Vector3(-0.56, 0, 0))
	for side: float in [-1, 1]:
		var end := c + Vector3.RIGHT * side * 1.07
		_box(TEAK, end + Vector3.UP * 0.23, Vector3(0.095, 0.068, 0.85))
		_pillow(c + Vector3(side * 0.51, 0.31, 0.22), Vector3(1.018, 0.52, 0.26), Color("f3e1b8"))
		_pillow(c + Vector3(side * 0.78, 0.34, -0.04), Vector3(0.42, 0.46, 0.26),
			Color("32a89c" if side > 0 else "db6734"), -side * 0.23)
		_suspend(end, side)


func _suspend(end: Vector3, side: float) -> void:
	var knot := end + Vector3(side * 0.065, 1.05, 0)
	var hook := Vector3(knot.x + side * 0.2, 4.0, knot.z)
	for dz: float in [-0.36, 0.36]:
		var peg := end + Vector3(0, -0.15, dz)
		_turn(BRASS, peg, 0.054, 0.17)
		_turn(_bronze, peg + Vector3.UP * 0.2, 0.038, 0.4)
		_rope(peg + Vector3.UP * 0.38, knot, 0.021)
	_rope(knot, hook, 0.029)
	for at: Vector3 in [knot, hook - Vector3.UP * 0.08]:
		_turn(BRASS, at, 0.044, 0.13)
		for i in 4:
			_turn(_cord, at + Vector3.UP * (i - 1.5) * 0.021, 0.049, 0.016)


# A folded runner with two cream bands, draped from the pillow over the cane rail.
func _throw(at: Vector3) -> void:
	var fabric := _cloth.duplicate() as StandardMaterial3D
	fabric.cull_mode = BaseMaterial3D.CULL_DISABLED
	var weave := SurfaceTool.new()
	weave.begin(Mesh.PRIMITIVE_TRIANGLES)
	var folds := [Vector2(0.07, 0.38), Vector2(0.08, 0.53), Vector2(0.14, 0.59),
		Vector2(0.3, 0.59), Vector2(0.37, 0.56), Vector2(0.45, 0.39), Vector2(0.47, 0.31),
		Vector2(0.48, 0.12), Vector2(0.48, 0.085), Vector2(0.48, 0.055), Vector2(0.48, 0.04), Vector2(0.48, -0.055)]
	for row in folds.size() - 1:
		weave.set_color(Color("ffda8d" if row in [7, 9] else "288e88").srgb_to_linear())
		for col in 16:
			for offset: Vector2 in [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.ZERO, Vector2.ONE, Vector2.DOWN]:
				var edge: Vector2 = folds[row + int(offset.y)]
				var u := (col + offset.x) / 16.0
				var sag := sin(u * 16) * 0.013
				weave.set_uv(Vector2(u, -edge.y + edge.x))
				weave.add_vertex(at + Vector3((u - 0.5) * 0.42, edge.y + sag, edge.x + sag))
	weave.generate_normals()
	weave.generate_tangents()
	_batch[fabric] = weave


# Round the edges of a subdivided box while preserving its broad fabric faces.
func _pillow(at: Vector3, size: Vector3, tint: Color, tilt := 0.0) -> void:
	var box := BoxMesh.new()
	box.size = size
	box.subdivide_width = 18
	box.subdivide_height = 8
	box.subdivide_depth = 8
	var arrays := box.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var inner := size * 0.5 - Vector3.ONE * 0.1
	for i in vertices.size():
		var core := vertices[i].clamp(-inner, inner)
		normals[i] = core.direction_to(vertices[i])
		vertices[i] = core + normals[i] * 0.1
	var colors := PackedColorArray()
	colors.resize(vertices.size())
	colors.fill(tint.srgb_to_linear())
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_append(_cloth, mesh, Transform3D(Basis(Vector3.BACK, tilt), at))


func _side_table() -> void:
	var foot := Vector3(-1.92, 0, -10.2)
	_turn(_cane, foot + Vector3.UP * 0.24, 0.24, 0.48, 0.15)
	_turn(_bronze, foot + Vector3.UP * 0.04, 0.248, 0.06)
	_turn(BRASS, foot + Vector3.UP * 0.47, 0.24, 0.028)
	_turn(_cane, foot + Vector3.UP * 0.51, 0.31, 0.064)
	_solid(foot + Vector3.UP * 0.27, Vector3(0.56, 0.54, 0.56))
	_turn(_bronze, foot + Vector3.UP * 0.55, 0.19, 0.02)
	_turn(_silk, foot + Vector3.UP * 0.66, 0.075, 0.2)
	_turn(BRASS, foot + Vector3.UP * 0.77, 0.097, 0.034, 0.072)
	for i in 8:
		_turn(_bronze, foot + Vector3.UP * 0.66 + Vector3.RIGHT.rotated(Vector3.UP, i * PI / 4) * 0.083, 0.005, 0.21)
