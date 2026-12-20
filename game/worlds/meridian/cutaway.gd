extends RefCounted

const Binder = preload("res://core/presentation/desk_binder.gd")
# Studio batches by material, not height: Lamps includes the pendant bars,
# GalleryWalnut the full-height ribs, and Panorama even the oculus glazing.
const SHELL := ["Coffers", "Beams", "Reveals", "Oculus", "Armillary", "Lamps",
	"Rear", "Cab", "Drives", "PortDoor", "StarboardDoor", "Niche", "Type", "Curtainwall",
	"Panorama", "Pause", "GalleryLow", "GalleryDrawn", "GalleryWalnut", "GalleryPale"]
const ROOMS := ["Reading room", "Studio", "Gallery"]
var _binder: Binder
var _shell: Array[GeometryInstance3D] = []
var _halos: Array[MeshInstance3D] = []
var _lights: Array[Light3D] = []
var _view: Environment
var _amount := 0.0


func _init(binder: Binder) -> void:
	_binder = binder
	var world := binder.get_parent() as Node3D
	binder.changed.connect(_show_helpers)
	_show_helpers()
	# Atmosphere owns the live sky and the day/night cycle. Never edit it.
	_view = world.get_world_3d().environment.duplicate() as Environment
	_view.volumetric_fog_enabled = false
	_view.background_mode = Environment.BG_COLOR
	_view.background_color = Color("101c20")
	for part: String in SHELL:
		_collect(world.get_node("Studio/" + part))
	for part: String in ["District", "rack", "lift_panel", "room_sign_1", "room_sign_2", "room_sign_3"]:
		_collect(world.get_node(part))
	# The pendant toggles its internal diffuser on every status change. Leave
	# visibility to it so a floor flip can't bring back a floating bar.
	for station in binder.stations:
		var pendant: Binder.Pendant = station.slot.get_meta(&"pendant")
		_halos.append(pendant.get_child(0, true) as MeshInstance3D)
	for light: Light3D in world.find_children("*", "Light3D", true, false):
		if light.distance_fade_enabled:
			_lights.append(light)


func _collect(node: Node) -> void:
	if node is GeometryInstance3D and (node as GeometryInstance3D).visible:
		_shell.append(node)
	for child in node.get_children():
		_collect(child)


# Travel and live roster changes create new miniatures under the same desks.
func _show_helpers(distance := 0.0) -> void:
	for station in _binder.stations:
		for part: GeometryInstance3D in station.team.find_children("*", "GeometryInstance3D", true, false):
			part.visibility_range_end = distance


func reveal(camera: Camera3D, amount: float) -> void:
	if amount == _amount:
		return
	_amount = amount
	camera.environment = _view if amount >= 0.5 else null
	for light in _lights:
		if is_instance_valid(light):
			light.distance_fade_enabled = amount < 0.5
	for halo in _halos:
		if is_instance_valid(halo):
			halo.transparency = amount
	for mesh in _shell:
		if is_instance_valid(mesh):
			mesh.transparency = amount
			mesh.visible = amount < 1.0


func restore(camera: Camera3D) -> void:
	reveal(camera, 0.0)
	if is_instance_valid(_binder):
		_binder.changed.disconnect(_show_helpers)
		_show_helpers(Binder.Team.Miniature.DRAW_DISTANCE)
