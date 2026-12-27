extends Node3D

## The furniture is baked into each world. These sockets are cushion centers,
## in floor coordinates, with the forward direction in radians.
const MERIDIAN := [
	Vector3(15.08, -1.05, -3.13), Vector3(15.05, -2.1, -0.94),
	Vector3(-15.8, 0.23, -1.52), Vector3(-14.98, 0.23, -1.72),
	Vector3(-13.54, -1.55, 0.03), Vector3(-15.98, 2.94, 1.24), Vector3(-15.18, 2.94, 1.46),
]
const HEARTH := [
	Vector3(14.25, -0.22, -3.30), Vector3(15.20, -2.35, -0.65),
	Vector3(-15.94, 0, -2), Vector3(-15.06, 0, -2),
	Vector3(-17, 1.42, -0.35), Vector3(-13.85, -1.42, -0.35), Vector3(-16.85, 2.45, 1.45),
]
const SELVA := [
	Vector3(15.22, -1.05, -3.15), Vector3(15.22, -2.10, -0.60),
	Vector3(-15.94, PI, 1.62), Vector3(-15.06, PI, 1.62),
	Vector3(-17.05, PI / 2, -0.35), Vector3(-13.85, -PI / 2, -0.35), Vector3(-15.5, 0.16, -2.02),
]

## Floor waypoints from the gallery round the coffee tables to each couch. The
## navigation mesh stops short of them all.
const MERIDIAN_ROUTES := [
	[Vector2(13.4, -2.85)], [Vector2(13.4, -1.25)],
	# Behind the library the gallery is cut off, so these two come from the south.
	[Vector2(-17.1, 2.85), Vector2(-17.55, 2.2), Vector2(-17.55, 1.3), Vector2(-16.52, -0.72), Vector2(-16.19, -0.92), Vector2(-15.9, -1.0)],
	[Vector2(-17.1, 2.85), Vector2(-17.55, 2.2), Vector2(-17.55, 1.3), Vector2(-16.52, -0.72), Vector2(-16.19, -0.92), Vector2(-15.9, -1.0)],
	[Vector2(-13.0, 1.6), Vector2(-14.02, 0.75)],
	[Vector2(-13.0, 1.6), Vector2(-14.25, 0.95), Vector2(-15.0, 0.75)],
	[Vector2(-13.0, 1.6), Vector2(-14.25, 0.95)],
]
const HEARTH_ROUTES := [
	[Vector2(13.2, -2.55)], [Vector2(13.2, -1.0), Vector2(14.2, -1.05)],
	[Vector2(-12.85, -1.3), Vector2(-14.5, -1.35), Vector2(-15.06, -1.38)],
	[Vector2(-12.85, -1.3), Vector2(-14.5, -1.35)],
	[Vector2(-12.85, -1.3), Vector2(-14.5, -1.35), Vector2(-16.4, -1.0)],
	[Vector2(-12.85, -1.3), Vector2(-14.5, -1.05), Vector2(-14.5, -0.5)],
	[Vector2(-12.85, -1.3), Vector2(-14.5, -1.35), Vector2(-16.25, -0.95), Vector2(-16.25, 0.45)],
]
const SELVA_ROUTES := [
	[Vector2(13.2, -2.75)], [Vector2(13.2, -0.9)],
	[Vector2(-12.85, 0.9), Vector2(-14.5, 0.85), Vector2(-15.06, 0.85)],
	[Vector2(-12.85, 0.9), Vector2(-14.5, 0.85)],
	[Vector2(-12.85, 0.9), Vector2(-14.5, 0.85), Vector2(-16.45, 0.6)],
	[Vector2(-12.85, -1.2), Vector2(-14.45, -1.0)],
	[Vector2(-12.85, -1.0), Vector2(-13.9, -1.05)],
]


var approach: Vector3
var height := 0.46
## Gallery to the spot in front of the cushion where a pet starts climbing.
var route := PackedVector3Array()


func _init(world: StringName, index: int) -> void:
	var seats := MERIDIAN if world == &"meridian" else SELVA if world == &"selva" else HEARTH
	var seat: Vector3 = seats[index]
	set_meta(&"couch", true)
	position = Vector3(seat.x, 0, seat.z)
	rotation.y = seat.y
	approach = transform * (Vector3.BACK * 2.25)
	# The sofa backs onto a strip of navigation mesh cut off by the library.
	# Visitors use the gallery.
	if world == &"meridian" and index in [5, 6]:
		approach = Vector3(position.x, 0, 3.05)
	if world == &"meridian":
		height = 0.5
	var routes := MERIDIAN_ROUTES if world == &"meridian" else SELVA_ROUTES if world == &"selva" else HEARTH_ROUTES
	for point: Vector2 in routes[index]:
		route.append(Vector3(point.x, 0, point.y))
	# This armchair stands close to its table.
	var reach := 0.49 if world == &"meridian" and index == 4 else 0.58
	route.append(position + transform.basis.z * reach)
	_anchor(self, "seat_mascot", Vector3.UP * height)
	_anchor(self, "flag", Vector3(-0.3, height + 0.15, 0.3))
	var keys := _anchor(self, "keyboard", Vector3(0, height + 0.1, 0.30))
	_anchor(keys, "home", Vector3.UP * 0.018)
	_laptop(keys.position)
	_mug(height)
	hide()


func _anchor(parent: Node3D, id: String, at: Vector3, part := Node3D.new()) -> Node3D:
	part.name = id
	part.position = at
	parent.add_child(part)
	return part


func _laptop(at: Vector3) -> void:
	var casing := StandardMaterial3D.new()
	casing.albedo_color = Color("374349")
	casing.metallic = 0.66
	var trim := preload("res://worlds/shared/joinery.gd").new()
	trim._wall = StaticBody3D.new()
	add_child(trim._wall)
	trim._box(casing, at, Vector3(0.46, 0.018, 0.26))
	for i in 4:
		trim._box(trim.BRASS, at + Vector3(0, 0.01, i * 0.026), Vector3(0.36, 0.003, 0.021))
	var lid := at + Vector3(0, 0.14, 0.125)
	trim._box(casing, lid, Vector3(0.46, 0.278, 0.016))
	trim._commit()
	var monitor := MeshInstance3D.new()
	var screen := QuadMesh.new()
	screen.size = Vector2(0.432, 0.243)
	monitor.mesh = screen
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color("11252a")
	monitor.material_override = glass
	_anchor(self, "monitor_surface", lid + Vector3.BACK * 0.009, monitor)
	var eye := Camera3D.new()
	eye.fov = 34
	_anchor(self, "focus_camera", lid + Vector3.BACK * 0.45, eye)
	var lamp := _anchor(self, "lamp", lid + Vector3.UP * 0.16)
	var bulb := SpotLight3D.new()
	bulb.spot_range = 0.46
	bulb.rotation.x = -PI / 2
	_anchor(lamp, "Bulb", Vector3.ZERO, bulb)


func _mug(height: float) -> void:
	var mug := _anchor(self, "mug", Vector3(0.29, height, 0.15))
	_anchor(mug, "handle", Vector3(-0.05, 0.052, 0))
	var cup := CylinderMesh.new()
	cup.top_radius = 0.047
	cup.bottom_radius = 0.039
	cup.height = 0.1
	var ceramic := MeshInstance3D.new()
	ceramic.mesh = cup
	_anchor(mug, "Cup", Vector3.UP * 0.05, ceramic)
