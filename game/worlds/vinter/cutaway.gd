extends RefCounted

const Atmosphere = preload("atmosphere.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const Pendant = preload("res://worlds/shared/pendant.gd")

const SHELL := [
	"RoofSoffit",
	"PorchRoof",
	"RoofOuter",
	"RoofSnow",
	"RoofTrusses",
	"Lanterns",
]
const ROOMS := preload("floor.gd").ROOM_NAMES

var _binder: Binder
var _sky: Atmosphere
var _shell: Dictionary[GeometryInstance3D, float] = {}
var _halos: Array[MeshInstance3D] = []
var _lights: Array[Light3D] = []
var _washes: Dictionary[OmniLight3D, float] = {}
var _view: Environment
var _amount := 0.0


func _init(binder: Binder) -> void:
	_binder = binder
	var world := binder.get_parent() as Node3D
	_sky = world.get_node_or_null("Atmosphere") as Atmosphere
	binder.changed.connect(_show_helpers)
	_show_helpers()
	_view = world.get_world_3d().environment.duplicate() as Environment
	_view.volumetric_fog_enabled = false
	_view.background_mode = Environment.BG_COLOR
	_view.background_color = Color("101824")
	if _sky:
		_collect(_sky)
	for part: String in SHELL:
		var node := world.get_node_or_null("Cabin/" + part)
		if node:
			_collect(node)
	for part: String in ["Alpine", "HearthFlames", "rack", "lift_panel", "room_sign_1", "room_sign_2", "room_sign_3"]:
		var node := world.get_node_or_null(part)
		if node:
			_collect(node)
	# Collect even vacant fittings: travel can light a different room mid-cutaway.
	for neon in binder.neon_signs:
		_collect(neon)
		for wash: OmniLight3D in neon.find_children("*", "OmniLight3D", true, false):
			_washes[wash] = wash.light_energy
	for station in binder.stations:
		if station.slot.has_meta(&"pendant"):
			var pendant: Pendant = station.slot.get_meta(&"pendant")
			if pendant and pendant.get_child_count(true) > 0:
				var halo := pendant.get_child(0, true) as MeshInstance3D
				if halo:
					_halos.append(halo)
	for light: Light3D in world.find_children("*", "Light3D", true, false):
		if light.distance_fade_enabled:
			_lights.append(light)


func _collect(node: Node) -> void:
	if node is GeometryInstance3D and (node as GeometryInstance3D).visible:
		var mesh := node as GeometryInstance3D
		_shell[mesh] = mesh.transparency
	for child in node.get_children():
		_collect(child)


func _show_helpers(distance := 0.0) -> void:
	for station in _binder.stations:
		if station.team:
			for part: GeometryInstance3D in station.team.find_children("*", "GeometryInstance3D", true, false):
				part.visibility_range_end = distance


func reveal(camera: Camera3D, amount: float) -> void:
	if amount == _amount:
		return
	_amount = amount
	if is_instance_valid(_sky):
		_sky.cutaway(amount)
	camera.environment = _view if amount >= 0.9 else null
	for light in _lights:
		if is_instance_valid(light):
			light.distance_fade_enabled = amount < 0.5
	for wash in _washes:
		if is_instance_valid(wash):
			wash.light_energy = _washes[wash] * (1.0 - amount)
	for board in _binder.pr_boards.boards:
		if is_instance_valid(board):
			board.fade(amount)
	for halo in _halos:
		if is_instance_valid(halo):
			halo.transparency = amount
	for mesh: GeometryInstance3D in _shell:
		if is_instance_valid(mesh):
			mesh.transparency = lerpf(_shell[mesh], 1.0, amount)
			mesh.visible = amount < 1.0


func room_names() -> PackedStringArray:
	return PackedStringArray(ROOMS)


func restore(camera: Camera3D) -> void:
	reveal(camera, 0.0)
	if is_instance_valid(_binder):
		if _binder.changed.is_connected(_show_helpers):
			_binder.changed.disconnect(_show_helpers)
		_show_helpers(Binder.Team.Miniature.DRAW_DISTANCE)
