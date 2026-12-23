extends "res://tests/case.gd"

const Room = preload("res://worlds/meridian/meridian.tscn")
const Atmosphere = preload("res://worlds/meridian/atmosphere.gd")
const Pendant = preload("res://worlds/meridian/pendant.gd")
const Desk = preload("res://worlds/meridian/desk/hero_desk.gd")


func test_bound_volumes_reach_each_aisle_and_tables_without_losing_gallery_finishes() -> void:
	var room := Room.instantiate()
	var books := room.get_node("Studio/Books") as MeshInstance3D
	var gallery := ["ink", "wine", "sage", "paper"]
	var missing: Array[float] = [-28.735, -19.065, -17.935, 16.425]
	var table := false
	for surface in books.mesh.get_surface_count():
		var finish := books.get_active_material(surface) as StandardMaterial3D
		gallery.erase(finish.resource_name)
		if not finish.albedo_texture or not finish.albedo_texture.get_image().has_mipmaps():
			continue
		var vertices: PackedVector3Array = books.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
		for point in vertices:
			if point.y < 0.7:
				table = true
			for i in range(missing.size() - 1, -1, -1):
				if absf(point.x - missing[i]) < 0.4 and point.y > 0.8:
					missing.remove_at(i)
			if missing.is_empty() and table:
				break
	check(missing.is_empty() and table, "Mipmapped bindings on all four library faces and lounge tables")
	check(gallery.is_empty(), "Gallery sideboards still find all three bindings and page stock")
	room.free()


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


func test_ceiling_pools_leave_the_light_clusters_at_night() -> void:
	var room := Room.instantiate()
	var interior := preload("res://worlds/meridian/interior.gd").new()
	room.add_child(interior)
	interior.furnish(room)
	var ceiling: Array[OmniLight3D] = []
	for light: OmniLight3D in interior.find_children("*", "OmniLight3D", true, false):
		if light.position.y > 3:
			ceiling.append(light)
	check(ceiling.size() == 16, "Both rows of ceiling coffers")
	# Cross the cutoff in steps smaller than the daylight change tolerance.
	for house: float in [0.999, 0.9992, 0.9998, 1.0, 0.5, 0.0002, 0.0]:
		interior.illuminate(0, 0, 0, house, 0)
		var energy := 0.55 * (1.0 - house)
		for light in ceiling:
			check(is_equal_approx(light.light_energy, energy) and light.visible == (energy > 0.0005),
				"Coffer energy and visibility follow the house at %s" % house)
	interior.illuminate(0, 0, 0, 0, 1)
	for light in ceiling:
		check(not light.visible and light.light_energy == 0, "Cutaway turns the coffer off")
	room.free()


func test_night_fades_the_interior_below_a_breathing_desk_signal() -> void:
	var loader := preload("res://core/world_loader.gd").new()
	(Engine.get_main_loop() as SceneTree).root.add_child(loader)
	loader.switch_to(&"meridian")
	var room := loader.world
	var sky := room.get_node("Atmosphere") as Atmosphere
	var lamps := room.get_node("Studio/Lamps") as MeshInstance3D
	var bars := lamps.get_active_material(2) as StandardMaterial3D
	var cab := (room.get_node("Studio/Cab") as MeshInstance3D).get_active_material(2) as StandardMaterial3D
	var shades := (room.get_node("Studio/Bulbs") as MeshInstance3D).get_active_material(0) as StandardMaterial3D
	var shelves := (room.get_node("Studio/Library") as MeshInstance3D).get_active_material(2) as StandardMaterial3D
	var reveals := (room.get_node("Studio/Reveals") as MeshInstance3D).get_active_material(1) as StandardMaterial3D
	var ceiling: OmniLight3D
	var corridor: OmniLight3D
	for light: OmniLight3D in sky.find_children("*", "OmniLight3D", true, false):
		if light.position.y > 3:
			ceiling = light
		elif light.position.z > 5.5 and light.position.y < 0.5:
			corridor = light
	sky.capture(15, &"clear", true)
	check(is_equal_approx(ceiling.light_energy, 0.297) and is_equal_approx(shades.emission_energy_multiplier, 1.602),
		"Keep the clear afternoon fill and shade glow")
	sky.capture(15, &"rain", true)
	check(is_equal_approx(ceiling.light_energy, 0.55) and is_equal_approx(shades.emission_energy_multiplier, 2.2)
		and bars.emission_energy_multiplier == 0, "Rain still gets full daytime light")
	var station := loader.binder.stations[2]
	station.cues.apply({"key":"a", "attention":"blocked", "needsYou":true}, false, false)
	station.cues._pendant_pulse.custom_step(1.7)
	var pendant: Pendant = station.slot.get_meta(&"pendant")
	var halo := pendant.get_child(0, true) as MeshInstance3D
	var signal_light := halo.get_active_material(0) as StandardMaterial3D
	var trough := signal_light.emission_energy_multiplier
	sky.dusk(0.5)
	var twilight := shades.emission_energy_multiplier
	check(is_equal_approx(ceiling.light_energy, 0.275), "Ceiling hands off smoothly to the house")
	sky.capture(23, &"clear", true)
	check(ceiling.light_energy == 0 and corridor.light_energy > 0 and corridor.light_energy < 0.4,
		"No extra ceiling wash, just a low gallery pool")
	check(shades.emission_energy_multiplier < 0.8 and shades.emission_energy_multiplier < twilight and twilight < 2.2,
		"Shades fade through dusk instead of flaring")
	for strip: StandardMaterial3D in [shelves, reveals]:
		check(strip.emission_energy_multiplier > 0 and strip.emission_energy_multiplier < 0.4, "Low warm trim at night")
	check(bars.emission_energy_multiplier > 0 and bars.emission_energy_multiplier < trough * 0.5,
		"Neutral strips stay well below even the amber pulse minimum")
	var original := lamps.mesh.surface_get_material(2) as StandardMaterial3D
	check(cab.emission_energy_multiplier == original.emission_energy_multiplier, "Other house diffusers keep full output")
	var overview := preload("res://core/interaction/office_overview.gd").new()
	room.add_child(overview)
	overview.open(loader.binder, room.get_viewport().get_camera_3d())
	overview.advance(1.0)
	check(not lamps.visible and corridor.light_energy == 0, "Overview removes the strips and extra pools")
	overview.close()
	check(lamps.visible and bars.emission_energy_multiplier < trough * 0.5 and corridor.light_energy > 0
		and corridor.light_energy < 0.4 and ceiling.light_energy == 0, "Restore subdued night lighting")
	check(halo.visible and halo.transparency == 0 and signal_light.emission == Color("ff9c37")
		and signal_light.emission_energy_multiplier == trough, "The live amber signal survives dusk and overview")
	loader.free()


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


func test_gallery_grain_runs_along_every_post_and_rail_in_metres() -> void:
	var post := BoxMesh.new()
	post.size = Vector3(0.08, 4, 0.14)
	var rail := BoxMesh.new()
	rail.size = Vector3(3, 0.2, 0.12)
	var tool := SurfaceTool.new()
	tool.append_from(post, 0, Transform3D.IDENTITY)
	tool.append_from(rail, 0, Transform3D.IDENTITY)
	var arrays := preload("res://worlds/meridian/gallery.gd").veneer(tool.commit()).surface_get_arrays(0)
	var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	for box in 2:
		var bounds := Rect2(uv[box * 24], Vector2.ZERO)
		# BoxMesh lists the four corners of its front face at the even indices.
		for corner: int in [2, 4, 6]:
			bounds = bounds.expand(uv[box * 24 + corner])
		var expected := Vector2(4, 0.08) if box == 0 else Vector2(3, 0.2)
		check(bounds.size.distance_to(expected) < 0.001, "Grain along the longest edge: %s" % bounds.size)
