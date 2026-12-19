extends "res://tests/case.gd"

const Room := preload("res://worlds/meridian/meridian.tscn")
const Desk := preload("res://worlds/meridian/desk/hero_desk.tscn")
const SessionState := preload("res://core/session.gd")


func _session() -> SessionState:
	return (Engine.get_main_loop() as SceneTree).root.get_node("/root/Session") as SessionState


func test_only_the_close_folio_uses_reading_resolution_and_reflections() -> void:
	var view := SubViewport.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	var session := _session()
	var prev_preset := session.graphics.preset
	session.graphics.select("high")
	session.graphics.apply(view, null)
	var camera := Camera3D.new()
	view.add_child(camera)
	var room := Room.instantiate()
	var desks: Array[Node3D] = []
	for slot in room.find_children("desk_slot_*", "Marker3D", true, false):
		var desk := Desk.instantiate() as Node3D
		slot.add_child(desk)
		desks.append(desk)
	view.add_child(room)
	camera.make_current()
	var pendant_materials: Array[Material] = []
	var pendant_shadows := 0
	for slot: Node3D in room.find_children("desk_slot_*", "Marker3D", true, false):
		var pendant: SpotLight3D = slot.get_meta(&"pendant")
		check(pendant.global_position.is_equal_approx(slot.global_position + Vector3.UP * 2.82), "Pendant above %s" % slot.name)
		pendant_shadows += int(pendant.shadow_enabled)
		if pendant.shadow_enabled:
			check(pendant.light_cull_mask == 1 and pendant.shadow_caster_mask == 1, "Shadowed pendant caches static layer 1")
			var fill := pendant.get_child(1, true) as SpotLight3D
			check(fill != null and not fill.shadow_enabled and fill.light_cull_mask == 2, "Shadowless layer-2 mascot fill")
		var halo := pendant.get_child(0, true) as MeshInstance3D
		var glow := halo.get_active_material(0) as StandardMaterial3D
		check(halo.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "No halo shadows")
		check(glow.emission_enabled and not glow in pendant_materials, "Independent pendant emission")
		pendant_materials.append(glow)
	check(pendant_shadows == 1, "Only the reading bay pendant casts shadows")
	var materials: Dictionary[Material, Node3D] = {}
	for desk in desks:
		var glass := (desk.get_node("monitor_surface") as MeshInstance3D).material_override as StandardMaterial3D
		var card := desk.get_node("Terminal") as SubViewport
		check(glass.emission_texture == card.get_texture(), "Local idle card")
		check(card.size_2d_override == Vector2i(1920, 1080) and card.size_2d_override_stretch, "Keep the logical canvas")
		var cues := 0
		for piece: MeshInstance3D in desk.find_children("*", "MeshInstance3D", true, false):
			for i in piece.mesh.get_surface_count():
				var material := piece.get_active_material(i) as StandardMaterial3D
				if material and material.emission_enabled:
					check(not materials.has(material) or materials[material] == desk, "Local emission: %s" % piece.name)
					materials[material] = desk
					cues += 1
		check(cues >= 3, "Glass, lamp and signal checked")
	for focused in desks:
		camera.global_transform = (focused.get_node("focus_camera") as Camera3D).global_transform
		var pixels := 0
		var probes := 0
		var shadows := 0
		for desk in desks:
			if desk.has_method("_process"):
				desk.call("_process", 0.0)
			var card := desk.get_node("Terminal") as SubViewport
			pixels += card.size.x * card.size.y
			probes += int((desk.get_node("GlassProbe") as ReflectionProbe).visible)
			shadows += int((desk.get_node("lamp/Bulb") as SpotLight3D).shadow_enabled)
			if desk == focused:
				check(card.size == Vector2i(1920, 1080), "Full size at the seat")
				check((desk.get_node("GlassProbe") as ReflectionProbe).visible, "Close glass")
				check((desk.get_node("lamp/Bulb") as SpotLight3D).shadow_enabled, "Close shadows")
		check(pixels <= 2 * 1920 * 1080 and probes == 1 and shadows == 1, "One hero at %s" % focused.get_parent().name)
	session.graphics.select(prev_preset)
	view.free()


func test_low_preset_trims_meridian_shadows_probes_and_distant_detail() -> void:
	var view := SubViewport.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	var session := _session()
	var prev_preset := session.graphics.preset
	session.graphics.select("low")
	session.graphics.apply(view, null)
	var camera := Camera3D.new()
	view.add_child(camera)
	var room := Room.instantiate()
	var desk := Desk.instantiate() as Node3D
	room.get_node("desk_slot_reading_room").add_child(desk)
	view.add_child(room)
	camera.make_current()
	camera.global_transform = (desk.get_node("focus_camera") as Camera3D).global_transform
	desk.call("_process", 0.0)
	var card := desk.get_node("Terminal") as SubViewport
	check(card.size == Vector2i(1920, 1080), "Low still uses full reading resolution at the close desk")
	check(not (desk.get_node("GlassProbe") as ReflectionProbe).visible, "Low skips per-desk GlassProbe cubemap")
	check(not (desk.get_node("lamp/Bulb") as SpotLight3D).shadow_enabled, "Low skips per-desk close Bulb shadow")
	check((room.get_node("Lighting/Moon") as SpotLight3D).shadow_enabled, "Low keeps Moon hero shadow")
	check((room.get_node("Lighting/Pendant") as SpotLight3D).shadow_enabled, "Low keeps Pendant hero shadow")
	check(not (room.get_node("Lighting/Lounge") as OmniLight3D).shadow_enabled, "Low drops secondary Lounge shadow")
	check(not (room.get_node("Lighting/Bay") as OmniLight3D).shadow_enabled, "Low drops secondary Bay shadow")
	for child in room.get_node("District").get_children():
		if child is MultiMeshInstance3D and String(child.name).begins_with("Promenades_"):
			check(not (child as Node3D).visible, "Low hides street-level promenade trees")
	session.graphics.select("high")
	session.graphics.apply(view, null)
	check((desk.get_node("GlassProbe") as ReflectionProbe).visible, "Switching back to High restores GlassProbe")
	check((desk.get_node("lamp/Bulb") as SpotLight3D).shadow_enabled, "Switching back to High restores Bulb shadow")
	check((room.get_node("Lighting/Lounge") as OmniLight3D).shadow_enabled, "Switching back to High restores Lounge shadow")
	check((room.get_node("Lighting/EastBay") as ReflectionProbe).visible, "High keeps EastBay lounge reflections")
	check(is_zero_approx((room.get_node("Lighting/Moon") as SpotLight3D).light_size), "High keeps zero PCSS light_size")
	session.graphics.select("ultra")
	session.graphics.apply(view, null)
	check((room.get_node("Lighting/Moon") as SpotLight3D).light_size > 0.0, "Ultra enables physical PCSS light_size on Moon")
	check((room.get_node("Lighting/Pendant") as SpotLight3D).light_size > 0.0, "Ultra enables physical PCSS light_size on Pendant")
	session.graphics.select(prev_preset)
	view.free()


func test_meridian_desks_use_dynamic_gi_without_local_studio_bake() -> void:
	var view := SubViewport.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	var room := Room.instantiate()
	var desks: Array[Node3D] = []
	for slot in room.find_children("desk_slot_*", "Marker3D", true, false):
		var desk := Desk.instantiate() as Node3D
		slot.add_child(desk)
		desks.append(desk)
	view.add_child(room)
	for desk in desks:
		var slot_name := String(desk.get_parent().name)
		check(desk.get_node_or_null("JoineryGI") == null, "Drop studio JoineryGI in Meridian at %s" % slot_name)
		for part: MeshInstance3D in desk.find_children("*", "MeshInstance3D", true, false):
			check(part.gi_mode == GeometryInstance3D.GI_MODE_DYNAMIC,
				"All desk LODs must use dynamic GI in Meridian: %s/%s" % [slot_name, part.name])
	view.free()

	# Standalone desk studio has no room LightmapGI and keeps JoineryGI intact.
	var studio_view := SubViewport.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(studio_view)
	var studio := (load("res://worlds/meridian/desk/studio.tscn") as PackedScene).instantiate() as Node3D
	var studio_desk := preload("res://worlds/meridian/desk/hero_desk.gd").mount(studio)
	studio_view.add_child(studio)
	check(studio_desk.get_node_or_null("JoineryGI") is LightmapGI, "Standalone studio keeps JoineryGI")
	studio_view.free()
