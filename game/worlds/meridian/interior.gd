extends Node3D

# The house lights and baked bounce take over at night. These shadowless
# pools also reach the lightmapped architecture when the house is off.
var _pools: Dictionary[OmniLight3D, Vector2] = {}
var _silk: StandardMaterial3D
var _last_level := -1.0
var _last_house := -1.0


func furnish(room: Node) -> void:
	name = "Interior"
	_silk = _diffuser(room.get_node("Studio/Bulbs") as MeshInstance3D, 0)
	for fixture: String in ["Lounge", "Library", "Bay"]:
		var lamp := room.get_node("Lighting/" + fixture) as OmniLight3D
		_pool(lamp.position, 3.5, 2.4, 0.32)


func _diffuser(item: MeshInstance3D, surface: int) -> StandardMaterial3D:
	# The packed shades share 'lamp' with the pendant bars.
	var local := item.get_active_material(surface).duplicate() as StandardMaterial3D
	item.set_surface_override_material(surface, local)
	return local


func _pool(at: Vector3, reach: float, day: float, night: float) -> OmniLight3D:
	var light := OmniLight3D.new()
	light.position = at
	light.light_bake_mode = Light3D.BAKE_DISABLED
	light.light_color = Color("ffdaab")
	light.light_specular = 0.12
	light.light_volumetric_fog_energy = 0.0
	light.omni_range = reach
	light.omni_attenuation = 0.72
	light.distance_fade_enabled = true
	light.distance_fade_length = 5.0
	add_child(light)
	_pools[light] = Vector2(day, night)
	return light


func apply_graphics(preset: String) -> void:
	for light in _pools:
		light.distance_fade_begin = 12.0 if preset == "low" else 30.0 if preset == "ultra" else 18.0


func illuminate(daylight: float, cloud: float, rain: float, house: float) -> void:
	var level := 1.0 - daylight * (0.46 - 0.28 * cloud - 0.18 * rain)
	if absf(level - _last_level) < 0.0005 and absf(house - _last_house) < 0.0005:
		return
	_last_level = level
	_last_house = house
	_silk.emission_energy_multiplier = 0.9 + level * 1.3
	for light in _pools:
		var energy := _pools[light]
		light.light_energy = lerpf(energy.x * level, energy.y, house)
