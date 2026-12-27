extends Node3D

const Laptop = preload("laptop.gd")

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
## Coffee stands on the cushion beside the pet, or on the arm of an armchair
## with no room there: couch index to [x, height of that top].
const MERIDIAN_ARMS := {1: Vector2(0.32, 0.74), 4: Vector2(0.32, 0.74)}
const HEARTH_ARMS := {3: Vector2(0.28, 0.596)}
const SELVA_ARMS := {2: Vector2(0.27, 0.586)}

## The throw pillow behind a sitter flattens between their back and the sofa's.
const PILLOW_BACK := -0.2
const PILLOW_FRONT := -0.14
const PILLOW_GIVE := 0.4

var approach: Vector3
var height := 0.46
var laptop: Laptop
var _pillow: MeshInstance3D
var _pillow_home: Transform3D
var _pillow_depth := Vector2.ZERO
var _give := 0.0
var _weight := -1.0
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
	var arms := MERIDIAN_ARMS if world == &"meridian" else SELVA_ARMS if world == &"selva" else HEARTH_ARMS
	var rest: Vector2 = arms.get(index, Vector2(0.29, 0.528) if world == &"meridian" else Vector2(0.275, 0.437))
	_mug(rest)
	hide()


func _anchor(parent: Node3D, id: String, at: Vector3, part := Node3D.new()) -> Node3D:
	part.name = id
	part.position = at
	parent.add_child(part)
	return part


func _laptop(at: Vector3) -> void:
	var screen := _anchor(self, "monitor_surface", at, MeshInstance3D.new()) as MeshInstance3D
	var card := SubViewport.new()
	card.name = "Terminal"
	add_child(card)
	laptop = _anchor(self, "Laptop", Vector3.ZERO, Laptop.new(screen, card, at)) as Laptop
	# The screen faces the pet, and its head fills an over-the-shoulder view,
	# so sitting down looks at the glass from in front of its face.
	var eye := Camera3D.new()
	eye.fov = 55
	eye.rotation = Vector3(-0.66, PI, 0)
	_anchor(self, "focus_camera", at + Vector3(0, 0.3, -0.04), eye)
	var lamp := _anchor(self, "lamp", at + Vector3(0, 0.36, 0.2))
	var bulb := SpotLight3D.new()
	bulb.spot_range = 0.46
	bulb.rotation.x = -PI / 2
	_anchor(lamp, "Bulb", Vector3.ZERO, bulb)


## Each world bakes its throw pillows as one mesh, one contiguous block of
## vertices and triangles apiece. Slice it so an occupied seat's can give way.
static func split_pillows(pillows: MeshInstance3D, couches: Array) -> void:
	if not pillows.mesh:
		return
	var pieces := _pieces(pillows.mesh)
	if pieces.is_empty():
		return
	for piece: ArrayMesh in pieces:
		var part := MeshInstance3D.new()
		part.mesh = piece
		part.gi_mode = pillows.gi_mode
		part.cast_shadow = pillows.cast_shadow
		pillows.add_child(part)
		var center := part.to_global(piece.get_aabb().get_center())
		for couch: Node3D in couches:
			var local := couch.to_local(center)
			if absf(local.x) < 0.5 and absf(local.z) < 0.5 and local.y < 1.4:
				couch.call(&"claim_pillow", part)
				break
	pillows.mesh = null


static func _pieces(mesh: Mesh) -> Array[ArrayMesh]:
	var result: Array[ArrayMesh] = []
	var arrays := mesh.surface_get_arrays(0)
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	# A pillow starts at the first triangle made wholly of unseen vertices.
	var starts: Array[Vector2i] = []
	var top := -1
	for i in range(0, indices.size(), 3):
		var low := mini(indices[i], mini(indices[i + 1], indices[i + 2]))
		if low > top:
			starts.append(Vector2i(i, low))
		top = maxi(top, maxi(indices[i], maxi(indices[i + 1], indices[i + 2])))
	starts.append(Vector2i(indices.size(), top + 1))
	for k in starts.size() - 1:
		var from := starts[k]
		var to := starts[k + 1]
		var piece := []
		piece.resize(Mesh.ARRAY_MAX)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
		var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		piece[Mesh.ARRAY_VERTEX] = points.slice(from.y, to.y)
		piece[Mesh.ARRAY_NORMAL] = normals.slice(from.y, to.y)
		piece[Mesh.ARRAY_TANGENT] = tangents.slice(from.y * 4, to.y * 4)
		piece[Mesh.ARRAY_COLOR] = colors.slice(from.y, to.y)
		piece[Mesh.ARRAY_TEX_UV] = uvs.slice(from.y, to.y)
		var own := indices.slice(from.x, to.x)
		for i in own.size():
			own[i] -= from.y
			# A triangle reaching back means this is not the baked layout.
			if own[i] < 0:
				return []
		piece[Mesh.ARRAY_INDEX] = own
		var part := ArrayMesh.new()
		part.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, piece)
		part.surface_set_material(0, mesh.surface_get_material(0))
		result.append(part)
	return result


func claim_pillow(pillow: MeshInstance3D) -> void:
	_pillow = pillow
	_pillow_home = pillow.global_transform
	var into := global_transform.affine_inverse() * _pillow_home
	_pillow_depth = Vector2(INF, -INF)
	for vertex: Vector3 in (pillow.mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
		var z := (into * vertex).z
		_pillow_depth = Vector2(minf(_pillow_depth.x, z), maxf(_pillow_depth.y, z))


## While a pet climbs on or off, its walk says how much of its weight is here.
func press(weight: float) -> void:
	_weight = weight


func present(occupied: bool, settled: bool, focused: bool, reduced: bool, delta: float) -> void:
	var weight := _weight if _weight >= 0.0 else float(occupied and settled)
	_weight = -1.0
	var give := weight if reduced else move_toward(_give, weight, delta / PILLOW_GIVE)
	if _pillow and give != _give:
		_give = give
		var back := minf(_pillow_depth.x, PILLOW_BACK)
		var flat := minf(1.0, (PILLOW_FRONT - back) / (_pillow_depth.y - _pillow_depth.x))
		var depth := lerpf(1.0, flat, give)
		var squash := Transform3D(Basis.from_scale(Vector3(1, 1, depth)),
			Vector3(0, 0, lerpf(_pillow_depth.x, back, give) - _pillow_depth.x * depth))
		_pillow.global_transform = global_transform * squash * global_transform.affine_inverse() * _pillow_home
	laptop.advance(focused or occupied and settled, focused or reduced, delta)
	# The coffee comes and goes with the laptop, so a turning pet never wades through it.
	var mug := $mug as Node3D
	mug.visible = laptop.shown > 0.0
	($mug/Cup as MeshInstance3D).transparency = 1.0 - laptop.shown
	# The lamp lights the work, never a pet climbing past a shut laptop.
	($lamp as Node3D).visible = ($monitor_surface as Node3D).visible
	visible = occupied or laptop.shown > 0.0


func _mug(rest: Vector2) -> void:
	var mug := _anchor(self, "mug", Vector3(rest.x, rest.y, 0.15))
	mug.hide()
	_anchor(mug, "handle", Vector3(-0.05, 0.052, 0))
	var cup := CylinderMesh.new()
	cup.top_radius = 0.047
	cup.bottom_radius = 0.039
	cup.height = 0.1
	var ceramic := MeshInstance3D.new()
	ceramic.mesh = cup
	_anchor(mug, "Cup", Vector3.UP * 0.05, ceramic)
