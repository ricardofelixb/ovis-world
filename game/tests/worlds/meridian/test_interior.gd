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


func test_rain_lights_the_gallery_and_stacks_without_leaving_floating_fixtures_in_overview() -> void:
	var loader := preload("res://core/world_loader.gd").new()
	(Engine.get_main_loop() as SceneTree).root.add_child(loader)
	loader.switch_to(&"meridian")
	var room := loader.world
	var sky := room.get_node("Atmosphere") as Atmosphere
	sky.capture(15, &"rain", true)
	var west := false
	var east := false
	var shelf := false
	var indirect := false
	var fills := sky.find_children("*", "OmniLight3D", true, false)
	for light: OmniLight3D in fills:
		var p := light.global_position
		check(light.distance_fade_enabled and not light.shadow_enabled and light.omni_range <= 7,
			"Bounded, shadowless accent")
		if not light.visible or light.light_energy <= 0 or light.light_bake_mode == Light3D.BAKE_STATIC:
			continue
		west = west or (p.y < 2.5 and p.z > 5.5 and p.x < -4)
		east = east or (p.y < 2.5 and p.z > 5.5 and p.x > 11)
		shelf = shelf or (p.x < -19 and p.y < 0.5 and absf(p.z) < 2)
		indirect = indirect or (p.y > 3 and absf(p.x) < 8)
	check(west and east and shelf and indirect, "Real fill on both promenades, shelf bases and ceiling")
	var fittings := sky.find_children("*", "MeshInstance3D", true, false)
	check(not fittings.is_empty(), "Gallery has physical fittings")
	fittings.append(room.get_node("Studio/Bulbs"))
	var overview := preload("res://core/interaction/office_overview.gd").new()
	room.add_child(overview)
	overview.open(loader.binder, room.get_viewport().get_camera_3d())
	overview.advance(1.0)
	for item: MeshInstance3D in fittings:
		check(not item.is_visible_in_tree(), "No fitting without its support: %s" % item.name)
	sky.capture(13, &"clear", true)
	overview.close()
	for item: MeshInstance3D in fittings:
		check(item.is_visible_in_tree(), "Restore %s" % item.name)
	for light: OmniLight3D in fills:
		check(light.distance_fade_enabled and light.light_energy > 0, "Return to lit clear day")
	loader.free()


func test_cabinets_are_solid_and_clear_of_the_promenade_on_mount() -> void:
	var view := SubViewport.new()
	view.own_world_3d = true
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	var room := Room.instantiate() as Node3D
	view.add_child(room)
	var sky := Atmosphere.new()
	room.add_child(sky)
	var space := room.get_world_3d().direct_space_state
	var query := PhysicsShapeQueryParameters3D.new()
	var walker := CapsuleShape3D.new()
	walker.radius = 0.29
	walker.height = 1.75
	query.shape = walker
	for x: float in [-24.1, -13.9, -8.55, 13.65]:
		var west := x < 0
		query.transform.origin = Vector3(x, 0.93, 6.22 if west else 6.48)
		var solid := false
		for hit: Dictionary in space.intersect_shape(query):
			var collider: Node = hit.collider
			if sky.is_ancestor_of(collider):
				solid = true
		check(solid, "Cabinet solid on mount at %s" % x)
		query.transform.origin.z = 5.5 if west else 4.75
		check(space.intersect_shape(query).is_empty(), "Clear shoulder at the navigation edge")
	view.free()
