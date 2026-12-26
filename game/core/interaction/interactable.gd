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
## A pull request card and the board it hangs on.
var card: Node3D
var board: Node3D
var page_delta := 0
var _face := Transform3D.IDENTITY
var _turned := AABB()
var _surfaces: Array[MeshInstance3D] = []
var _plate: Node3D
var _rest: float
var _rim := ShaderMaterial.new()


func _init(center: Vector3, size: Vector3) -> void:
	bounds = AABB(center - size / 2, size)


## Bounds that follow a face turned at an angle, and count only from its front (+Z).
func turn(face: Transform3D, local: AABB) -> void:
	bounds = face * local
	_face = face.affine_inverse()
	_turned = local


func contact(origin: Vector3, ray: Vector3) -> Variant:
	var point: Variant = bounds.intersects_ray(origin, ray)
	if point == null or not _turned.has_volume():
		return point
	var direction := _face.basis * ray
	point = _turned.intersects_ray(_face * origin, direction) if direction.z < 0 else null
	if point == null:
		return null
	var at: Vector3 = point
	return _face.affine_inverse() * at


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
