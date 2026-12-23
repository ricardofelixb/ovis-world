extends RefCounted

# Assemble the whole run once, one surface per finish, like the packed
# gallery framing. Coordinates face the promenade (-Z).
const WOOD := preload("res://decor/finishes/walnut.tres")
const BRASS := preload("brass.tres")
const PLANT := preload("res://decor/botany/monstera.tscn")
const LEDGE := 0.525
const TOP := 0.905
var _batch: Dictionary[Material, SurfaceTool] = {}
var _shade: StandardMaterial3D
var _ceramic := StandardMaterial3D.new()
var _bindings: Array[Material] = []
var _pages: Material
var _wall: StaticBody3D


func build(parent: Node3D, books: MeshInstance3D, shade: StandardMaterial3D, pool: Callable) -> void:
	_shade = shade
	_ceramic.albedo_color = Color("48736c")
	_ceramic.roughness = 0.25
	for surface in books.mesh.get_surface_count():
		var finish := books.get_active_material(surface)
		match finish.resource_name:
			"ink", "wine", "sage": _bindings.append(finish)
			"paper": _pages = finish
	_wall = StaticBody3D.new()
	_wall.name = "GalleryFittings"
	# Each backplate lands on a rib, clear of the glass at x = -18.5.
	for rib: int in [12, 50, 79, 110, 147]:
		_sconce(Vector3(-28.9 + 0.16 * rib, 2.04, 6.57), pool)
	for x: float in [11.86, 15.45]:
		_sconce(Vector3(x, 2.04, 6.85), pool)
	_sideboard(-24.1, 6.22, LEDGE, -1, pool)
	_sideboard(-13.9, 6.22, LEDGE, 1, pool)
	_sideboard(-8.55, 6.22, LEDGE, -1, pool)
	_sideboard(13.65, 6.48, 0, 1, pool)
	_commit()
	# Register the completed body so all four shapes exist on the first query.
	parent.add_child(_wall)


func _commit() -> void:
	for finish in _batch:
		var item := MeshInstance3D.new()
		item.mesh = _batch[finish].commit()
		if finish == WOOD:
			item.mesh = veneer(item.mesh)
		item.material_override = finish
		item.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_wall.add_child(item)


# BoxMesh stretches its UVs over every box, which turns the grain across posts.
# Lay it in metres along each box's longest edge instead.
static func veneer(boxes: Mesh) -> ArrayMesh:
	var arrays := boxes.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
	for start in range(0, vertices.size(), 24):
		var box := AABB(vertices[start], Vector3.ZERO)
		for i in range(start, start + 24):
			box = box.expand(vertices[i])
		var grain := Vector3.ZERO
		grain[box.get_longest_axis_index()] = 1.0
		for i in range(start, start + 24):
			var normal := normals[i]
			var along := grain if absf(normal.dot(grain)) < 0.9 else Vector3(grain.z, grain.x, grain.y)
			var point := vertices[i]
			var depth := point.dot(normal)
			uv[i] = Vector2(point.dot(along) + depth, depth * 0.47 - point.dot(normal.cross(along)))
			for axis in 3:
				tangents[i * 4 + axis] = along[axis]
			tangents[i * 4 + 3] = 1.0
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TANGENT] = tangents
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _sconce(at: Vector3, pool: Callable) -> void:
	_box(BRASS, at + Vector3(0, 0, -0.016), Vector3(0.125, 0.68, 0.032))
	_box(WOOD, at + Vector3(0, 0, -0.037), Vector3(0.104, 0.65, 0.014))
	var center := at + Vector3(0, 0, -0.204)
	_turn(_shade, center, 0.071, 0.48)
	for side: int in [-1, 1]:
		var cap := center + Vector3.UP * (0.25 * side)
		_box(BRASS, cap + Vector3(0, 0, 0.095), Vector3(0.042, 0.032, 0.134))
		_turn(BRASS, cap, 0.081, 0.038)
		_turn(BRASS, cap + Vector3.UP * (0.038 * side), 0.049, 0.04)
		_turn(BRASS, cap - Vector3.UP * (0.042 * side), 0.074, 0.007)
	pool.call(center, 2.55, 1.13, 0.86)


func _sideboard(x: float, z: float, bottom: float, hand: int, pool: Callable) -> void:
	var foot := Vector3(x, bottom, z)
	var top := Vector3(x, TOP, z)
	_cabinet(foot, TOP - bottom)
	_lamp(top + Vector3.RIGHT * (0.738 * hand), pool)
	_books(top, hand)
	var plant := PLANT.instantiate() as MeshInstance3D
	plant.position = top - Vector3.RIGHT * (0.787 * hand)
	plant.scale = Vector3.ONE * 0.34
	plant.rotation.y = hand * 0.7
	plant.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
	plant.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_wall.add_child(plant)


func _cabinet(foot: Vector3, height: float) -> void:
	var front := foot + Vector3(0, height * 0.5 + 0.029, -0.242)
	# A recessed toe, brass reveal, inset door pairs and overhanging cap.
	_box(WOOD, foot + Vector3.UP * 0.04, Vector3(2.04, 0.08, 0.405))
	_box(BRASS, foot + Vector3.UP * 0.082, Vector3(2.08, 0.008, 0.43))
	_box(WOOD, front + Vector3(0, 0, 0.25), Vector3(2.21, height - 0.114, 0.476))
	_box(WOOD, foot + Vector3.UP * (height - 0.014), Vector3(2.26, 0.028, 0.535))
	for i in 4:
		var door := front + Vector3.RIGHT * ((i - 1.5) * 0.544)
		_box(WOOD, door, Vector3(0.535, height - 0.14, 0.028))
		var pull := door + Vector3(0.215 if i % 2 == 0 else -0.215, 0, -0.044)
		_turn(BRASS, pull, 0.009, 0.124)
		for side: int in [-1, 1]:
			_box(BRASS, pull + Vector3(0, side * 0.04, 0.016), Vector3(0.014, 0.014, 0.034))
	# Both footprints stay inside Floor.BLOCKS, including shoulder clearance.
	var shape := BoxShape3D.new()
	shape.size = Vector3(2.26, height, 0.535)
	var collision := CollisionShape3D.new()
	collision.shape = shape
	collision.position = foot + Vector3.UP * height * 0.5
	_wall.add_child(collision)


func _books(top: Vector3, hand: int) -> void:
	for i in _bindings.size():
		var book := top + Vector3((0.12 - i * 0.025) * hand, 0.025 + i * 0.05, -0.026)
		var yaw := (0.09 * i - 0.06) * hand
		var width := 0.365 - 0.028 * i
		var binding := _bindings[i]
		var spine := book + Vector3(0, 0, -0.12).rotated(Vector3.UP, yaw)
		_box(_pages, book, Vector3(width - 0.012, 0.042, 0.238), yaw)
		_box(binding, spine, Vector3(width, 0.044, 0.01), yaw)
		for side: int in [-1, 1]:
			var band := Vector3(side * (width * 0.5 - 0.029), 0, -0.006)
			_box(BRASS, spine + band.rotated(Vector3.UP, yaw), Vector3(0.005, 0.046, 0.003), yaw)
			_box(binding, book + Vector3.UP * (side * 0.023), Vector3(width, 0.004, 0.25), yaw)


func _lamp(at: Vector3, pool: Callable) -> void:
	_turn(BRASS, at + Vector3.UP * 0.011, 0.105, 0.022)
	var body := SphereMesh.new()
	body.radius = 0.138
	body.height = 0.291
	body.radial_segments = 32
	body.rings = 16
	_add(_ceramic, body, at + Vector3.UP * 0.151)
	_turn(_ceramic, at + Vector3.UP * 0.29, 0.083, 0.11, 0.043)
	_turn(BRASS, at + Vector3.UP * 0.088, 0.13, 0.006)
	_turn(BRASS, at + Vector3.UP * 0.344, 0.05, 0.018)
	_turn(BRASS, at + Vector3.UP * 0.4, 0.016, 0.1)
	var center := at + Vector3.UP * 0.566
	_turn(_shade, center, 0.222, 0.27, 0.151)
	_turn(BRASS, center - Vector3.UP * 0.135, 0.224, 0.007)
	_turn(BRASS, center + Vector3.UP * 0.135, 0.153, 0.007)
	_turn(BRASS, center + Vector3.UP * 0.15, 0.016, 0.03)
	pool.call(center, 2.45, 1.0, 0.75)


func _turn(finish: Material, at: Vector3, radius: float, height: float, top := -1.0) -> void:
	var piece := CylinderMesh.new()
	piece.bottom_radius = radius
	piece.top_radius = top if top > 0 else radius
	piece.height = height
	piece.radial_segments = 32
	piece.rings = 0
	_add(finish, piece, at)


func _box(finish: Material, at: Vector3, size: Vector3, yaw := 0.0) -> void:
	var box := BoxMesh.new()
	box.size = size
	_add(finish, box, at, yaw)


func _add(finish: Material, mesh: PrimitiveMesh, at: Vector3, yaw := 0.0) -> void:
	if not _batch.has(finish):
		_batch[finish] = SurfaceTool.new()
	_batch[finish].append_from(mesh, 0, Transform3D(Basis(Vector3.UP, yaw), at))
