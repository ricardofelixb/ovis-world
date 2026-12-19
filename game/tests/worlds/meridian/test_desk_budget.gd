extends "res://tests/case.gd"

const Room := preload("res://worlds/meridian/meridian.tscn")
const Desk := preload("res://worlds/meridian/desk/hero_desk.tscn")


func test_only_the_close_folio_uses_reading_resolution_and_reflections() -> void:
	var view := SubViewport.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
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
	view.free()
