extends RefCounted

# Batch the framing by finish, rather than submitting every stile separately.
const WOOD := preload("res://decor/finishes/walnut.tres")
const BRASS := preload("res://worlds/meridian/brass.tres")
const GLASS := preload("res://worlds/meridian/glass.tres")
const STONE := preload("res://decor/finishes/travertine.tres")
var _tools: Dictionary[Material, SurfaceTool] = {}


func build(studio: Node) -> void:
	# Low iron returns on the studio. Two thin safety lines pick up the skyline.
	for x: float in [-11.75, -3.25]:
		_screen(Vector3(x, 0, -1.7), PI/2, 10.4, 6)
	for x: float in [-10.31, -4.69]:
		_screen(Vector3(x, 0, 3.5), 0, 2.88, 2)
	# Close the back of the bookcase, leaving a 2.9 m walk-through at its end.
	_screen(Vector3(-18.5, 0, -4.9), PI/2, 4.0, 3)
	_box(WOOD, Vector3(-18.5, 1.98, -0.41), Vector3(0.16, 3.96, 4.98))
	_screen(Vector3(-18.5, 0, 5.9), PI/2, 2.0, 1)
	for z: float in [2.05, 4.95]:
		_box(WOOD, Vector3(-18.5, 1.98, z), Vector3(0.38, 3.96, 0.2))
	# Portals. Only the team room has no doors or sidelights on the gallery.
	_header(Vector3(8.1, 0, 3.5), 0, 7.8)
	_header(Vector3(-7.5, 0, 3.5), 0, 3.0)
	_header(Vector3(-18.5, 0, 3.5), PI/2, 3.0)
	# Ribbed acoustic lining and a continuous stone ledge along the promenade.
	for i in 156:
		_box(WOOD, Vector3(-28.9 + 0.16*i, 2, 6.66), Vector3(0.065, 4, 0.18))
	_box(STONE, Vector3(-16.5, 0.47, 6.28), Vector3(25, 0.11, 0.8))
	_box(WOOD, Vector3(-16.5, 0.21, 6.41), Vector3(25, 0.42, 0.47))
	for mat in _tools:
		var item := MeshInstance3D.new()
		item.name = "Gallery" + mat.resource_name.get_slice(" ", 0)
		item.mesh = _tools[mat].commit()
		item.material_override = mat
		item.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		if mat == GLASS:
			item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		studio.add_child(item)
		item.owner = studio
		if mat == WOOD or mat == GLASS:
			item.create_trimesh_collision()
			for child in item.find_children("*", "Node", true, false):
				child.owner = studio


func _screen(origin: Vector3, yaw: float, width: float, panes: int) -> void:
	var axis := Vector3.RIGHT.rotated(Vector3.UP, yaw)
	_box(GLASS, origin + Vector3.UP*2, Vector3(width, 4, 0.012), yaw)
	for y: float in [0.25, 1.12, 1.16, 3.05]:
		_box(BRASS, origin + Vector3.UP*y, Vector3(width, 0.012, 0.036), yaw)
	for y: float in [0.11, 3.12, 3.9]:
		_box(WOOD, origin + Vector3.UP*y, Vector3(width, 0.2 if y < 1 else 0.09, 0.12), yaw)
	for i in panes + 1:
		var post := origin + axis * width * (float(i)/panes - 0.5)
		_box(WOOD, post + Vector3.UP*2, Vector3(0.08, 4, 0.14), yaw)
		_box(BRASS, post + Vector3.UP*2, Vector3(0.013, 4, 0.15), yaw)


func _header(origin: Vector3, yaw: float, width: float) -> void:
	_box(WOOD, origin + Vector3.UP*3.09, Vector3(width, 0.22, 0.36), yaw)
	_box(BRASS, origin + Vector3.UP*2.98, Vector3(width, 0.025, 0.38), yaw)
	for side: int in [-1, 1]:
		var hanger := Vector3(side * (width/2 - 0.15), 3.6, 0).rotated(Vector3.UP, yaw)
		_box(BRASS, origin + hanger, Vector3(0.034, 0.86, 0.034))


func _box(mat: Material, at: Vector3, size: Vector3, yaw := 0.0) -> void:
	if not _tools.has(mat):
		_tools[mat] = SurfaceTool.new()
	var box := BoxMesh.new()
	box.size = size
	_tools[mat].append_from(box, 0, Transform3D(Basis(Vector3.UP, yaw), at))
