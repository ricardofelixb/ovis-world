extends "res://tests/case.gd"

const Room = preload("res://worlds/meridian/meridian.tscn")
const Atmosphere = preload("res://worlds/meridian/atmosphere.gd")
const Pendant = preload("res://worlds/meridian/pendant.gd")
const Desk = preload("res://worlds/meridian/desk/hero_desk.gd")


func test_sofa_shades_and_pools_follow_clouds_without_claiming_desk_cues() -> void:
	var room := Room.instantiate() as Node3D
	var desk := Desk.mount(room)
	(Engine.get_main_loop() as SceneTree).root.add_child(room)
	var sky := Atmosphere.new()
	room.add_child(sky)
	sky.capture(15, &"clear", true)
	var shades := room.get_node("Studio/Bulbs") as MeshInstance3D
	var silk := shades.get_active_material(0) as StandardMaterial3D
	var bars := (room.get_node("Studio/Lamps") as MeshInstance3D).get_active_material(2) as StandardMaterial3D
	var clear := silk.emission_energy_multiplier
	check(clear > 0 and bars.emission_energy_multiplier == 0, "Only sofa shades glow in daylight")
	var bulb := desk.get_node("lamp/Bulb") as SpotLight3D
	var pendant := room.get_node("Lighting/Pendant") as Pendant
	bulb.light_energy = 4.5
	pendant.show_status(Color.CYAN, 0.85)
	var cue := pendant.light_energy
	var centers := [Vector3(-13.55, 1.47, -1.05), Vector3(-17.08, 1.47, 1.73), Vector3(14.38, 1.47, -3.68)]
	var pools: Dictionary[OmniLight3D, float] = {}
	for light: OmniLight3D in room.find_children("*", "OmniLight3D", true, false):
		if light.visible and light.light_energy > 0 and light.global_position in centers:
			centers.erase(light.global_position)
			pools[light] = light.light_energy
	check(centers.is_empty(), "A live pool centered inside each pleated shade")
	sky.weather.set_state(&"rain", 12)
	sky._process(6)
	var midway := silk.emission_energy_multiplier
	sky._process(6)
	check(clear < midway and midway < silk.emission_energy_multiplier, "Continuous rainy afternoon lift")
	for light in pools:
		check(light.light_energy > pools[light], "More light on upholstery in rain")
	check(bulb.light_energy == 4.5 and pendant.light_energy == cue and pendant.light_color == Color.CYAN,
		"Weather leaves the active bulb and pendant alone")
	room.free()
