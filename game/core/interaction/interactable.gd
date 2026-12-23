extends RefCounted

signal hovered
signal unhovered
signal activated
signal focused
signal unfocused

var bounds: AABB
var approach: Vector3
var action: String
var key := ""
var identity: Array = []
var desk: Node3D
var room := -1
var workspace: Array[String] = []
var miniature := false
var tabbable := true
var max_distance := INF
var cycle_team: Callable
var _surfaces: Array[MeshInstance3D] = []
var _plate: Node3D
var _rest: float
var _rim := ShaderMaterial.new()


func _init(center: Vector3, size: Vector3) -> void:
	bounds = AABB(center - size / 2, size)


func highlight(object: Node3D, plate: Node3D = null) -> void:
	_rim.shader = preload("rim.gdshader")
	if object is MeshInstance3D:
		_surfaces.append(object)
	_surfaces.append_array(object.find_children("*", "MeshInstance3D", true, false))
	_plate = plate
	if plate:
		_rest = plate.position.y
	hovered.connect(_light.bind(true))
	unhovered.connect(_light.bind(false))


func _light(on: bool) -> void:
	for mesh in _surfaces:
		if is_instance_valid(mesh):
			mesh.material_overlay = _rim if on else null
	if is_instance_valid(_plate):
		_plate.position.y = _rest + (0.004 if on else 0.0)
