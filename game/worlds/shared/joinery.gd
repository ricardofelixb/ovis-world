extends RefCounted

# Shared architectural joinery batching: one surface per finish with metre-scale
# grain UVs aligned to each box's longest edge.
const WOOD := preload("res://decor/finishes/walnut.tres")
const BRASS := preload("res://decor/finishes/brass.tres")

var _batch: Dictionary[Material, SurfaceTool] = {}
var _wall: StaticBody3D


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
