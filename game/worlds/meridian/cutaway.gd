extends RefCounted

# Studio batches by material, not height: Lamps includes the pendant bars,
# GalleryWalnut the full-height ribs, and Panorama even the oculus glazing.
const SHELL := ["Coffers", "Beams", "Reveals", "Oculus", "Armillary", "Lamps",
	"Rear", "Cab", "Drives", "PortDoor", "StarboardDoor", "Niche", "Type", "Curtainwall",
	"Panorama", "Pause", "GalleryLow", "GalleryDrawn", "GalleryWalnut", "GalleryPale"]
const ROOMS := ["Reading room", "Studio", "Gallery"]
var _hidden: Array[Node3D] = []
var _lights: Array[Light3D] = []
var _halos: Array[MeshInstance3D] = []
const Binder = preload("res://core/presentation/desk_binder.gd")
var _binder: Binder


func _init(binder: Binder, camera: Camera3D) -> void:
	_binder = binder
	var world := binder.get_parent() as Node3D
	binder.changed.connect(_show_helpers)
	_show_helpers()
	# Atmosphere owns the live sky and the day/night cycle. Never edit it.
	var view := world.get_world_3d().environment.duplicate() as Environment
	view.volumetric_fog_enabled = false
	view.background_mode = Environment.BG_COLOR
	view.background_color = Color("101c20")
	camera.environment = view
	for part: String in SHELL:
		_hide(world.get_node("Studio/" + part) as Node3D)
	for part: String in ["District", "rack", "lift_panel", "room_sign_1", "room_sign_2", "room_sign_3"]:
		_hide(world.get_node(part) as Node3D)
	# The pendant script toggles its diffuser on every status change. Leave
	# visibility to it so a floor flip can't bring back a floating bar.
	for station in binder.stations:
		var pendant: Binder.Pendant = station.slot.get_meta(&"pendant")
		var halo := pendant.get_child(0, true) as MeshInstance3D
		halo.transparency = 1.0
		_halos.append(halo)
	for light: Light3D in world.find_children("*", "Light3D", true, false):
		if light.distance_fade_enabled:
			_lights.append(light)
			light.distance_fade_enabled = false


func _hide(node: Node3D) -> void:
	if node.visible:
		_hidden.append(node)
		node.hide()


# Travel and live roster changes create new miniatures under the same desks.
func _show_helpers(distance := 0.0) -> void:
	for station in _binder.stations:
		for part: GeometryInstance3D in station.team.find_children("*", "GeometryInstance3D", true, false):
			part.visibility_range_end = distance


func restore() -> void:
	if is_instance_valid(_binder):
		_binder.changed.disconnect(_show_helpers)
		_show_helpers(Binder.Team.Miniature.DRAW_DISTANCE)
	for halo in _halos:
		if is_instance_valid(halo):
			halo.transparency = 0.0
	for node in _hidden:
		if is_instance_valid(node):
			node.show()
	for light in _lights:
		if is_instance_valid(light):
			light.distance_fade_enabled = true
