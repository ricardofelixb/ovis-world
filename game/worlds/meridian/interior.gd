extends Node3D

# The house lights and baked bounce take over at night. These shadowless
# pools also reach the lightmapped architecture when the house is off.
var _pools: Dictionary[OmniLight3D, Vector2] = {}
var _silk: StandardMaterial3D
var _shelves: StandardMaterial3D
var _reveals: StandardMaterial3D
var _last_level := -1.0
var _last_house := -1.0
var _last_cutaway := -1.0


func furnish(room: Node) -> void:
	name = "Interior"
	_silk = local_diffuser(room.get_node("Studio/Bulbs") as MeshInstance3D)
	for fixture: String in ["Lounge", "Library", "Bay"]:
		var lamp := room.get_node("Lighting/" + fixture) as OmniLight3D
		_pool(lamp.position, 3.35, 1.42, 0.18)
	_shelves = local_diffuser(room.get_node("Studio/Library") as MeshInstance3D)
	_reveals = local_diffuser(room.get_node("Studio/Reveals") as MeshInstance3D)
	_stacks(-28.735, -1.16, 1)
	_stacks(-19.065, -0.56, -1)
	_stacks(-17.935, -0.56, 1)
	_stacks(16.425, -1.32, -1)
	preload("gallery.gd").new().build(self, room.get_node("Studio/Books") as MeshInstance3D, _silk, _pool)
	# The stone lip conceals a wash along the recessed walnut plinth.
	for i in 13:
		_plinth(Vector3(-28.35 + 1.96 * i, 0.35, 5.98), 1.76)
	# The dark felt return has no stone to bounce light back onto the doors.
	_pool(Vector3(13.65, 2.76, 5.18), 3.32, 1.21, 1.05)
	_ceiling()


func _ceiling() -> void:
	# Broad overlapping bounce from the coffer reveals, not the desk bars.
	for x: float in [-26, -20, -14, -8, -2, 4, 10, 16]:
		for z: float in [-3, 3]:
			var fill := _pool(Vector3(x, 3.21, z), 6.4, 0.55, 0.0)
			fill.light_color = Color("ffedd8")
			fill.light_specular = 0
			fill.omni_attenuation = 0.42


func _stacks(x: float, z: float, facing: int) -> void:
	# Overlap along each 4.6 m toe kick. The packed halo
	# strips under the higher shelves share a wider wash over the spines.
	for offset: float in [-1.71, -0.57, 0.57, 1.71]:
		_plinth(Vector3(x + facing * 0.22, 0.21, z + offset), 1.18)
	for offset: float in [-1.12, 1.12]:
		_pool(Vector3(x + facing * 0.71, 2.35, z + offset), 2.69, 1.12, 0.34)


func _plinth(at: Vector3, reach: float) -> void:
	var wash := _pool(at, reach, 1.34, 1.05)
	wash.omni_attenuation = 0.12
	wash.light_specular = 0
	wash.light_color = Color("ffd39b")


func local_diffuser(item: MeshInstance3D) -> StandardMaterial3D:
	# Each batch has one diffuser. Localize it without depending on surface
	# order or changing the shared lamp and halo used by the house circuit.
	for surface in item.mesh.get_surface_count():
		var original := item.mesh.surface_get_material(surface) as StandardMaterial3D
		if original and original.emission_enabled:
			var local := original.duplicate() as StandardMaterial3D
			item.set_surface_override_material(surface, local)
			return local
	return null


func _pool(at: Vector3, reach: float, day: float, night: float) -> OmniLight3D:
	var light := OmniLight3D.new()
	light.position = at
	light.light_bake_mode = Light3D.BAKE_DISABLED
	light.light_color = Color("ffdaab")
	light.light_specular = 0.036
	light.light_volumetric_fog_energy = 0.0
	light.omni_range = reach
	light.omni_attenuation = 0.72
	light.distance_fade_enabled = true
	light.distance_fade_length = 5.0
	add_child(light)
	_pools[light] = Vector2(day, night)
	return light


func apply_graphics(preset: String) -> void:
	var distance := 12.0 if preset == "low" else 30.0 if preset == "ultra" else 18.0
	for light in _pools:
		light.distance_fade_begin = distance * (0.65 if light.omni_range < 2 else 1.0)


func illuminate(daylight: float, cloud: float, rain: float, house: float, cutaway: float) -> void:
	var level := 1.0 - daylight * (0.46 - 0.28 * cloud - 0.18 * rain)
	# Only throttle daylight drift at full output. Tiny changes during a
	# house or cutaway fade can cross the pool visibility threshold.
	if cutaway == _last_cutaway and house == _last_house:
		if level == _last_level or (house == 0 and cutaway == 0 and absf(level - _last_level) < 0.0005):
			return
	_last_level = level
	_last_house = house
	_last_cutaway = cutaway
	# The overview has its own house pools. Fade the extra light out with
	# its fittings, and recompute from the live weather on the way back.
	var output := Vector2(level * (1.0 - house), house * 0.3) * (1.0 - cutaway)
	visible = cutaway < 1.0
	# Rain can demand full daytime output. Dim only as the house takes over.
	var glow := lerpf(1.0, 0.25, house)
	_silk.emission_energy_multiplier = (0.9 + level * 1.3) * glow
	_shelves.emission_energy_multiplier = (0.35 + level * 0.63) * glow
	_reveals.emission_energy_multiplier = (0.28 + 0.53 * level) * glow
	for light in _pools:
		var energy := _pools[light].dot(output)
		if light.light_energy != energy:
			light.light_energy = energy
		# Forward+ still clusters visible lights with zero energy.
		var lit := energy > 0.0005
		if light.visible != lit:
			light.visible = lit
