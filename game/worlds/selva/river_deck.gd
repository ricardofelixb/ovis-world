extends "res://worlds/shared/joinery.gd"

# The extension meets the baked north rim at -7.69, capping its recessed step.
# Batch by finish, but keep the canopy separate for the office cutaway.
const TEAK := preload("res://decor/finishes/teak.tres")
const CANE := preload("res://decor/finishes/rattan.tres")
const JUTE := preload("res://decor/finishes/jute_rug.tres")
const BASALT := preload("res://decor/finishes/mossy_rock.tres")
const EAVE := 3.1
const NORTH := -13.0

var _cord := JUTE.duplicate() as StandardMaterial3D
var _bronze := BRASS.duplicate() as StandardMaterial3D
var _silk := StandardMaterial3D.new()


func build(world: Node3D, cushion: Vector3) -> void:
	_wall = StaticBody3D.new()
	_wall.name = "RiverDeck"
	_cord.albedo_color = Color("d99e5c")
	_cord.uv1_scale = Vector3(0.8, 6, 1)
	_bronze.albedo_color = Color("563b30")
	_silk.resource_name = "silk"
	_silk.albedo_color = Color("ffdb97")
	_silk.emission_enabled = true
	_silk.emission = Color("ffb858")
	_silk.emission_energy_multiplier = 3.0
	_platform()
	_swing(cushion)
	_side_table()
	_finish(_wall)
	world.add_child(_wall)


func _finish(parent: Node3D) -> void:
	for material in _batch:
		var part := MeshInstance3D.new()
		var mesh := _batch[material].commit()
		part.mesh = veneer(mesh) if material == TEAK else mesh
		part.mesh.surface_set_material(0, material)
		part.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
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
	_box(TEAK, Vector3(0, 4.1, -10.2), Vector3(5.32, 0.23, 0.19))
	for x: float in [-2.55, 2.55]:
		_box(TEAK, Vector3(x, 4.27, -10.25), Vector3(0.25, 0.22, 5.4))


func _rope(a: Vector3, b: Vector3, radius: float) -> void:
	var braid := CylinderMesh.new()
	braid.top_radius = radius
	braid.bottom_radius = radius
	braid.height = a.distance_to(b)
	braid.radial_segments = 10
	braid.rings = 0
	var axis := Basis(Quaternion(Vector3.UP, a.direction_to(b)))
	if not _batch.has(_cord):
		_batch[_cord] = SurfaceTool.new()
	_batch[_cord].append_from(braid, 0, Transform3D(axis, (a + b) * 0.5))


func _swing(c: Vector3) -> void:
	_solid(c + Vector3.UP * 0.13, Vector3(2.26, 0.69, 0.92))
	_box(TEAK, c + Vector3.DOWN * 0.17, Vector3(2.24, 0.105, 0.89))
	_box(CANE, c + Vector3(0, 0.21, 0.39), Vector3(2.06, 0.57, 0.065))
	_box(TEAK, c + Vector3(0, 0.5, 0.39), Vector3(2.18, 0.06, 0.082))
	_pillow(c + Vector3(0, -0.02, -0.04), Vector3(2.04, 0.23, 0.82), Color("fff0cf"))
	for side: float in [-1, 1]:
		var end := c + Vector3.RIGHT * side * 1.07
		_box(TEAK, end + Vector3.UP * 0.23, Vector3(0.095, 0.068, 0.85))
		_pillow(c + Vector3(side * 0.53, 0.27, 0.22), Vector3(1.04, 0.51, 0.26), Color("f3e1b8"))
		_pillow(c + Vector3(side * 0.78, 0.29, -0.04), Vector3(0.42, 0.44, 0.26), Color("32a89c" if side > 0 else "db6734"))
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


# Round the edges of a subdivided box while preserving its broad fabric faces.
func _pillow(at: Vector3, size: Vector3, tint: Color) -> void:
	var cloth := JUTE.duplicate() as StandardMaterial3D
	cloth.albedo_color = tint
	cloth.uv1_scale = Vector3(1.7, 0.95, 1)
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
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_batch[cloth] = SurfaceTool.new()
	_batch[cloth].append_from(mesh, 0, Transform3D(Basis.IDENTITY, at))


func _side_table() -> void:
	var foot := Vector3(-1.92, 0, -10.2)
	_turn(BASALT, foot + Vector3.UP * 0.24, 0.24, 0.48, 0.15)
	_turn(BRASS, foot + Vector3.UP * 0.47, 0.24, 0.028)
	_turn(CANE, foot + Vector3.UP * 0.51, 0.31, 0.064)
	_solid(foot + Vector3.UP * 0.27, Vector3(0.56, 0.54, 0.56))
	_turn(_bronze, foot + Vector3.UP * 0.55, 0.19, 0.02)
	_turn(_silk, foot + Vector3.UP * 0.66, 0.075, 0.2)
	_turn(BRASS, foot + Vector3.UP * 0.77, 0.097, 0.034, 0.072)
