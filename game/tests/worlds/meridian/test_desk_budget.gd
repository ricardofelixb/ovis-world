extends "res://tests/case.gd"

const District = preload("res://decor/district/district.gd")
const Room := preload("res://worlds/meridian/meridian.tscn")
const Desk := preload("res://worlds/meridian/desk/hero_desk.tscn")
const SessionState := preload("res://core/session.gd")
const Atmosphere := preload("res://worlds/meridian/atmosphere.gd")


func _session() -> SessionState:
	return (Engine.get_main_loop() as SceneTree).root.get_node("/root/Session") as SessionState


func test_only_the_close_folio_uses_reading_resolution_and_reflections() -> void:
	var view := SubViewport.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	var session := _session()
	var prev_preset := session.graphics.preset
	session.graphics.select("medium")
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
		var glass := (desk.get_node("monitor_surface") as MeshInstance3D).material_override as ShaderMaterial
		var card := desk.get_node("Terminal") as SubViewport
		check(is_same(glass.get_shader_parameter("card"), card.get_texture()), "Local idle card")
		check(not materials.has(glass), "Local idle glass")
		materials[glass] = desk
		check(card.size_2d_override == Vector2i(1920, 1080) and card.size_2d_override_stretch, "Keep the logical canvas")
		var cues := 0
		for piece: MeshInstance3D in desk.find_children("*", "MeshInstance3D", true, false):
			for i in piece.mesh.get_surface_count():
				var material := piece.get_active_material(i) as StandardMaterial3D
				if material and material.emission_enabled:
					check(not materials.has(material) or materials[material] == desk, "Local emission: %s" % piece.name)
					materials[material] = desk
					cues += 1
		check(cues >= 2, "Lamp and signal checked")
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
				var probe := desk.get_node("GlassProbe") as ReflectionProbe
				check(probe.visible, "Close glass")
				check(probe.max_distance < 100.0 and not probe.cull_mask & District.DISTRICT_LAYER, "Glass skips the city it can't reach")
				check((desk.get_node("lamp/Bulb") as SpotLight3D).shadow_enabled, "Close shadows")
		check(pixels <= 2 * 1920 * 1080 and probes == 1 and shadows == 1, "One hero at %s" % focused.get_parent().name)
	session.graphics.select(prev_preset)
	view.free()


# Forward+ silently drops whatever a view holds past this limit, one limit per kind.
# The live office adds a status light per desk, the pull request boards, neon and lift.
func test_every_light_fits_the_cluster_limit() -> void:
	const LIVE := 24
	var limit: int = ProjectSettings.get_setting("rendering/limits/cluster_builder/max_clustered_elements")
	var session := _session()
	var prev_preset := session.graphics.preset
	# Only Ultra draws the floor shadow decals.
	session.graphics.select("ultra")
	var view := SubViewport.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	var room := Room.instantiate()
	for slot in room.find_children("desk_slot_*", "Marker3D", true, false):
		slot.add_child(Desk.instantiate())
	view.add_child(room)
	room.add_child(Atmosphere.new())
	for kind: String in ["OmniLight3D", "SpotLight3D", "Decal", "ReflectionProbe"]:
		var count := room.find_children("*", kind, true, false).size()
		check(count + LIVE <= limit, "%d %s and %d live ones must fit in %d" % [count, kind, LIVE, limit])
	view.free()
	session.graphics.select(prev_preset)


func test_only_live_presets_warm_one_probe_until_room_teardown() -> void:
	var view := SubViewport.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	var graphics := _session().graphics
	var previous := graphics.preset
	graphics.select("high")
	var room := Room.instantiate()
	view.add_child(room)
	check(room.find_children("*", "ReflectionProbe", false, false).is_empty(), "No warm-up at load")
	for preset: String in ["low", "high", "ultra", "ultra"]:
		graphics.select(preset)
		graphics.apply(view, null)
		var probes := room.find_children("*", "ReflectionProbe", false, false)
		check(probes.size() == int(preset != "low"), "One warm-up outside Low: " + preset)
		for probe: ReflectionProbe in probes:
			check(probe.reflection_mask == 0 and probe.cull_mask != 0, "Capture without lighting the room")
	for frame in 12:
		RenderingServer.frame_post_draw.emit()
	check(room.find_children("*", "ReflectionProbe", false, false).is_empty(), "Warm-up ends after 12 draws")
	graphics.apply(view, null)
	var pending := room.find_children("*", "ReflectionProbe", false, false)
	graphics.select(previous)
	view.free()
	RenderingServer.frame_post_draw.emit()
	check(pending.size() == 1 and not is_instance_valid(pending[0]), "Room owns the pending probe")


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
	session.graphics.select(prev_preset)
	view.free()


func _folio_ranges(desk: Node3D) -> Dictionary[String, Vector2]:
	var ranges: Dictionary[String, Vector2] = {}
	for part: MeshInstance3D in desk.find_children("SM_*", "MeshInstance3D", true, false):
		ranges[String(part.name)] = Vector2(part.visibility_range_begin, part.visibility_range_end)
	return ranges


func test_ultra_preset_raises_monitor_resolution_and_distance_fidelity() -> void:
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
	room.add_child(Atmosphere.new())
	view.add_child(room)
	camera.make_current()
	var hero := desks[0]
	var far := desks[desks.size() - 1]
	camera.global_transform = (hero.get_node("focus_camera") as Camera3D).global_transform
	for desk in desks:
		desk.call("_process", 0.0)
	var far_card := far.get_node("Terminal") as SubViewport
	check(far_card.size == Vector2i(1920, 1080), "High keeps far idle monitors at reading size")
	check((hero.get_node("GlassProbe") as ReflectionProbe).visible and not (far.get_node("GlassProbe") as ReflectionProbe).visible
		and not (far.get_node("lamp/Bulb") as SpotLight3D).shadow_enabled, "High keeps reflections and shadows close only")
	var authored := _folio_ranges(far)
	check(authored["SM_Joinery"] == Vector2(0.0, 3.5) and authored["SM_Joinery_LOD2"] == Vector2(8.0, 0.0),
		"High keeps authored Folio LOD ranges")
	var bulb := far.get_node("lamp/Bulb") as SpotLight3D
	var close_lamp := hero.get_node("lamp/Bulb") as SpotLight3D
	var overhead := room.get_node("Lighting/Pendant") as SpotLight3D
	var original_specular := overhead.light_specular
	var lounge := room.get_node("Lighting/Lounge") as OmniLight3D
	var fill := room.get_node("Lighting/North") as Light3D
	var pendant: SpotLight3D = room.get_node("desk_slot_%02d" % 2).get_meta(&"pendant")
	var sun := room.get_node("Atmosphere").find_children("*", "DirectionalLight3D", false, false)[0] as DirectionalLight3D

	session.graphics.select("ultra")
	session.graphics.apply(view, null)
	for desk in desks:
		desk.call("_process", 0.0)
		var card := desk.get_node("Terminal") as SubViewport
		check(card.size == Vector2i(1920, 1080), "Ultra idle monitor at full size: %s" % desk.get_parent().name)
		var glass := (desk.get_node("monitor_surface") as MeshInstance3D).material_override as ShaderMaterial
		check(glass.shader.code.contains("dFdx"), "Footprint-filtered idle monitor without viewport mipmaps")
	var ultra := _folio_ranges(far)
	for key: String in authored:
		check(ultra[key].is_equal_approx(authored[key] * 2.5), "Ultra scales %s LOD range" % key)
		if key.ends_with("_LOD1"):
			var piece := key.trim_suffix("_LOD1")
			check(is_equal_approx(ultra[piece].y, ultra[key].x) and is_equal_approx(ultra[key].y, ultra[piece + "_LOD2"].x)
				and is_zero_approx(ultra[piece + "_LOD2"].y), "Seamless Ultra LODs for %s" % piece)
	check(overhead.shadow_enabled and overhead.light_size > 0.0 and overhead.light_specular < original_specular,
		"Ultra softens the overhead shadow without blowing out brass highlights")
	check(close_lamp.shadow_enabled and close_lamp.light_size > 0.0 and close_lamp.light_size < overhead.light_size,
		"The desk lamp casts a tighter shadow than the overhead bar")
	check(not pendant.shadow_enabled and not bulb.shadow_enabled, "No extra shadow maps for secondary desks")
	check(lounge.light_size > 0.0 and sun.light_angular_distance > 0.0, "Soft lounge and daylight shadows")
	check(is_equal_approx(bulb.distance_fade_begin, 22.0), "Ultra desk bulb fades at 22 m")
	check(is_equal_approx(fill.distance_fade_begin, 30.0), "Ultra fill lights fade at 30 m")
	check(is_equal_approx(pendant.distance_fade_begin, 26.0), "Ultra secondary pendants fade at 26 m")
	check(sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
		and is_equal_approx(sun.directional_shadow_max_distance, 42.0), "Ultra sun uses 4 splits to 42 m")

	session.graphics.select("high")
	session.graphics.apply(view, null)
	check(overhead.light_size == 0 and close_lamp.light_size == 0 and lounge.light_size == 0
		and sun.light_angular_distance == 0, "High restores the original shadow filters")
	check(overhead.light_specular == original_specular, "High restores brass highlights")
	check(far_card.size == Vector2i(1920, 1080), "Back to High keeps far idle monitors at reading size")
	session.graphics.select("medium")
	session.graphics.apply(view, null)
	check(far_card.size == Vector2i(480, 270), "Medium shrinks far idle monitors")
	session.graphics.select("high")
	session.graphics.apply(view, null)
	check(_folio_ranges(far) == authored, "Back to High restores authored LOD ranges")
	check(is_equal_approx(bulb.distance_fade_begin, 12.0), "High desk bulb fade")
	check(is_equal_approx(fill.distance_fade_begin, 18.0), "High fill light fade")
	check(is_equal_approx(pendant.distance_fade_begin, 13.0), "High secondary pendant fade")
	check(sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		and is_equal_approx(sun.directional_shadow_max_distance, 26.0), "High sun uses 2 splits to 26 m")
	session.graphics.select(prev_preset)
	view.free()


func test_ultra_grounds_each_folio_on_parquet_only() -> void:
	var view := SubViewport.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	var graphics := _session().graphics
	var previous := graphics.preset
	graphics.select("ultra")
	var room := Room.instantiate()
	view.add_child(room)
	var floor_mesh := room.get_node("Studio/Parquet") as MeshInstance3D
	var slots := room.find_children("desk_slot_*", "Marker3D", true, false)
	for slot in slots:
		slot.add_child(Desk.instantiate())
	var studio := (load("res://worlds/meridian/desk/studio.tscn") as PackedScene).instantiate() as Node3D
	var isolated := preload("res://worlds/meridian/desk/hero_desk.gd").mount(studio)
	view.add_child(studio)
	for preset: String in ["ultra", "low", "medium", "high", "ultra"]:
		graphics.select(preset)
		graphics.apply(view, null)
		check(isolated.find_children("*", "Decal", true, false).is_empty(), "No shadow in the isolated studio")
		var masks := room.find_children("*", "Decal", true, false)
		if preset != "ultra":
			check(masks.is_empty() and floor_mesh.layers == 1, "No floor shadow work on " + preset)
			continue
		check(masks.size() == 12, "One Ultra floor shadow per station")
		if masks.size() != 12:
			continue
		var first := masks[0] as Decal
		check(first.cull_mask & floor_mesh.layers and not first.cull_mask & 3, "Only parquet, not furniture or mascots")
		for i in slots.size():
			var shadow := masks[i] as Decal
			check(shadow.global_transform.is_equal_approx((slots[i] as Node3D).global_transform)
				and shadow.texture_albedo == first.texture_albedo and shadow.cull_mask == first.cull_mask,
				"Shared mask follows rotated station %s" % slots[i].name)
		_check_footprints(first)
	graphics.select(previous)
	view.free()


func _check_footprints(shadow: Decal) -> void:
	var mask := shadow.texture_albedo.get_image()
	var origin := Vector2(mask.get_size()) / 2
	var scale := Vector2(mask.get_size()) / Vector2(shadow.size.x, shadow.size.z)
	# Local X/Z centres and foot offsets measured at floor level in folio.scn.
	for footprint: Vector4 in [Vector4(0, 0, 0.948, 0.331), Vector4(0, 0.65, 0.138, 0.138), Vector4(0.56, -0.63, 0.138, 0.138)]:
		var center := Vector2(footprint.x, footprint.y)
		var shade := mask.get_pixelv(Vector2i(origin + center * scale)).a
		check(shade > 0.1 and shade < 0.65, "Soft occlusion under tabletop and seats")
		for corner: Vector2 in [Vector2(-1, -1), Vector2(-1, 1), Vector2(1, -1), Vector2(1, 1)]:
			var foot := center + corner * Vector2(footprint.z, footprint.w)
			var pixel := origin + foot * scale
			var contact := mask.get_pixelv(Vector2i(pixel))
			var edge := mask.get_pixelv(Vector2i(pixel + corner * 0.05 * scale))
			check(contact.v == 0 and contact.a > shade and contact.a > edge.a and edge.a > 0,
				"Black contact softens outward at %s" % foot)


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

	# Standalone desk studio has no room LightmapGI and keeps JoineryGI intact.
	var studio_view := SubViewport.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(studio_view)
	var studio := (load("res://worlds/meridian/desk/studio.tscn") as PackedScene).instantiate() as Node3D
	var studio_desk := preload("res://worlds/meridian/desk/hero_desk.gd").mount(studio)
	studio_view.add_child(studio)
	var bake := studio_desk.get_node_or_null("JoineryGI") as LightmapGI
	check(bake and bake.light_data and bake.light_data.get_user_count() > 0, "Standalone studio keeps JoineryGI")
	var authored := _folio_ranges(studio_desk)
	for suffix: String in ["", "_LOD1", "_LOD2"]:
		var expected: Dictionary[Material, int] = {}
		for piece: String in ["Display", "Guest", "Joinery", "Keys", "Mascot", "Pivot", "Stationery", "Stem"]:
			var part := studio_desk.get_node("Folio/SM_" + piece + suffix) as MeshInstance3D
			var mesh := part.mesh as ArrayMesh
			for i in mesh.get_surface_count():
				var finish := part.get_active_material(i)
				expected[finish] = expected.get(finish, 0) + mesh.surface_get_array_index_len(i)
		var key := "SM_Joinery" + suffix
		var original := studio_desk.get_node("Folio/" + key) as MeshInstance3D
		var shared := (desks[0].get_node("Folio/" + key) as MeshInstance3D).mesh as ArrayMesh
		var actual: Dictionary[Material, int] = {}
		for i in shared.get_surface_count():
			actual[shared.surface_get_material(i)] = shared.surface_get_array_index_len(i)
		check(actual == expected and shared.get_surface_count() == expected.size(),
			"All authored triangles in one surface per material: " + key)
		for desk in desks:
			var lod := desk.get_node("Folio/" + key) as MeshInstance3D
			check(lod.mesh == shared and desk.get_node("Folio").get_child_count() == 6
				and desk.has_node("Folio/SM_Plate" + suffix), "Only shared joinery and local plates in Folio")
			for i in shared.get_surface_count():
				check(lod.get_active_material(i) == shared.surface_get_material(i), "Keep merged finish: %s/%d" % [key, i])
			var bounds := lod.custom_aabb if lod.custom_aabb.has_volume() else lod.get_aabb()
			check(bounds.get_center().is_equal_approx(original.get_aabb().get_center())
				and bounds.encloses(shared.get_aabb()), "Keep the original joinery LOD center and cover all pieces: " + key)
			check(Vector2(lod.visibility_range_begin, lod.visibility_range_end) == authored[key], "Keep ranges: " + key)
			var caster := GeometryInstance3D.SHADOW_CASTING_SETTING_ON if suffix == "_LOD2" else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			check(lod.cast_shadow == caster, "Only far joinery casts shadows: " + key)
	studio_view.free()
	view.free()


func _reflection_for(panes: MeshInstance3D, sampler: StringName, glass: ShaderMaterial = null) -> SubViewport:
	if not glass:
		glass = panes.material_override as ShaderMaterial
	for view: SubViewport in panes.find_children("*", "SubViewport", true, false):
		if glass.get_shader_parameter(sampler) == view.get_texture():
			return view
	return null


func test_ultra_windows_reflect_the_eye_across_the_north_wall() -> void:
	var view := SubViewport.new()
	view.size = Vector2i(1600, 900)
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	var graphics := _session().graphics
	var previous := graphics.preset
	var overrides := graphics.overrides.duplicate()
	graphics.select("ultra")
	var room := Room.instantiate()
	view.add_child(room)
	var eye := room.get_node("shot_glass") as Camera3D
	eye.make_current()
	graphics.apply(view, null)
	RenderingServer.frame_pre_draw.emit()
	var panes := room.get_node("Studio/Panorama") as MeshInstance3D
	var reflection := _reflection_for(panes, &"office")
	check(reflection != null, "One shared reflection for the north windows")
	if reflection:
		var camera := reflection.get_camera_3d()
		check(camera.global_position.is_equal_approx(Vector3(3.6, 1.48, -7.9)), "Eye mirrored about z = -7")
		check(camera.global_basis.z.is_equal_approx(eye.global_basis.z.bounce(Vector3.BACK)), "Match the viewing angle")
		check(camera.fov == eye.fov and camera.cull_mask & panes.layers == 0, "Match lens without capturing the glass")
		check(reflection.msaa_3d == Viewport.MSAA_4X and not reflection.use_taa and reflection.use_hdr_2d,
			"Resolve the linear office reflection with spatial coverage only")
		check(reflection.size == view.size, "Match the smaller window at native resolution")
		for dimensions: Vector2i in [Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(3840, 2160),
				Vector2i(1440, 2560), Vector2i(3440, 1440)]:
			view.size = dimensions
			RenderingServer.frame_pre_draw.emit()
			var target := reflection.size
			check(target.x * target.y <= 1920 * 1080 and (target.x + 1) * (target.y + 1) > 1920 * 1080,
				"Fill the 1080p reflection budget within whole pixels at %s" % dimensions)
			check(absf(target.aspect() / dimensions.aspect() - 1.0) < 0.001,
				"Keep the reflected lens aligned at %s" % dimensions)
		check(_reflection_for(panes, &"office") == reflection, "Resize the same north view")
		eye.rotation = Vector3(0, PI, 0)
		RenderingServer.frame_pre_draw.emit()
		check(reflection.render_target_update_mode == SubViewport.UPDATE_DISABLED, "Skip the wall behind the player")
		var inside := eye.position
		eye.position.z = -8
		RenderingServer.frame_pre_draw.emit()
		check(reflection.render_target_update_mode == SubViewport.UPDATE_DISABLED, "Skip the back face even in view")
		eye.position = inside
		view.size = Vector2i(1280, 720)
		eye.rotation = Vector3.ZERO
		eye.position.x += 1
		RenderingServer.frame_pre_draw.emit()
		check(reflection.render_target_update_mode != SubViewport.UPDATE_DISABLED
			and reflection.size == view.size and is_equal_approx(camera.global_position.x, eye.global_position.x),
			"Resume at the new size and eye position")
	var pause := room.get_node("Studio/Pause") as MeshInstance3D
	graphics.overrides["ssr"] = false
	graphics.apply(view, null)
	check(panes.material_override == null and panes.layers == 1
		and panes.find_children("*", "Camera3D", true, false).is_empty()
		and panes.find_children("*", "SubViewport", true, false).is_empty(), "Disabling SSR releases every view")
	check(pause.layers == 1 and pause.get_surface_override_material(1) == null
		and pause.get_active_material(1) == pause.mesh.surface_get_material(1), "SSR off restores the smoked pane")
	graphics.overrides["ssr"] = true
	graphics.apply(view, null)
	var restored := panes.find_children("*", "SubViewport", true, false)
	graphics.apply(view, null)
	check(restored.size() == 3 and panes.find_children("*", "SubViewport", true, false) == restored
		and panes.find_children("*", "Camera3D", true, false).size() == 3 and panes.layers != 1
		and panes.material_override != null and pause.get_active_material(1) is ShaderMaterial,
		"Reapplying Ultra reuses one capture per wall")
	graphics.select("high")
	graphics.apply(view, null)
	check(panes.material_override == null and panes.layers == 1 and pause.layers == 1
		and pause.get_surface_override_material(1) == null
		and panes.find_children("*", "SubViewport", true, false).is_empty(), "High restores the original glass")
	graphics.select(previous)
	graphics.overrides.assign(overrides)
	view.free()


func _west_frame_faces(mesh: Mesh) -> int:
	var points := mesh.get_faces()
	var count := 0
	for i in range(0, points.size(), 3):
		if maxf(points[i].x, maxf(points[i + 1].x, points[i + 2].x)) < -29.475:
			count += 1
	return count


func test_west_mirror_skips_only_the_frame_behind_the_smoked_pane() -> void:
	var view := SubViewport.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	var graphics := _session().graphics
	var previous := graphics.preset
	var overrides := graphics.overrides.duplicate()
	graphics.select("ultra")
	var room := Room.instantiate()
	var frame := room.get_node("Studio/Curtainwall") as MeshInstance3D
	var original := frame.mesh
	var sky := Atmosphere.new()
	room.add_child(sky)
	view.add_child(room)
	var sun := sky.find_children("*", "DirectionalLight3D", false, false)[0] as DirectionalLight3D
	var panes := room.get_node("Studio/Panorama") as MeshInstance3D
	var pause := room.get_node("Studio/Pause") as MeshInstance3D
	var west := _reflection_for(panes, &"office", pause.get_active_material(1) as ShaderMaterial)
	var north := _reflection_for(panes, &"office")
	var east := _reflection_for(panes, &"east_office")
	var eye := room.get_node("shot_glass") as Camera3D
	check((sun.shadow_caster_mask & pause.layers) != 0, "The bronze post on the smoked pane still casts a sun shadow")
	var pieces: Array[MeshInstance3D] = [frame]
	pieces.append_array(frame.find_children("*", "MeshInstance3D", true, false))
	var total := 0
	var skipped := 0
	for part in pieces:
		var points := part.mesh.get_faces().size()
		total += points
		check((sun.shadow_caster_mask & part.layers) != 0, "Every frame piece still casts sun shadows on the parquet")
		check((eye.cull_mask & north.get_camera_3d().cull_mask & east.get_camera_3d().cull_mask & part.layers) != 0,
			"Keep all frame pieces in the main, north and east views")
		if west.get_camera_3d().cull_mask & part.layers:
			check(_west_frame_faces(part.mesh) == 0, "No exterior mullions between the mirror camera and west glass")
		else:
			skipped += points
	check(total == original.get_faces().size() and skipped > 0 and skipped == 3 * _west_frame_faces(original),
		"Keep the distant frames and continuous sill in the west reflection")
	graphics.overrides["ssr"] = false
	graphics.apply(view, null)
	check(frame.mesh == original and frame.find_children("*", "MeshInstance3D", true, false).is_empty(),
		"Disabling SSR restores the packed curtain wall")
	graphics.select(previous)
	graphics.overrides.assign(overrides)
	view.free()


func test_ultra_corner_windows_track_and_cull_each_wall_independently() -> void:
	var view := SubViewport.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	var graphics := _session().graphics
	var previous := graphics.preset
	var overrides := graphics.overrides.duplicate()
	graphics.select("ultra")
	var room := Room.instantiate()
	view.add_child(room)
	var eye := room.get_node("shot_glass") as Camera3D
	eye.make_current()
	eye.keep_aspect = Camera3D.KEEP_WIDTH
	eye.fov = 56.0
	var panes := room.get_node("Studio/Panorama") as MeshInstance3D
	var partition := room.get_node("Studio/GalleryLow") as MeshInstance3D
	var original := preload("res://worlds/meridian/glass.tres")
	check(partition.get_active_material(0) == original and not is_same(original.get_shader_parameter(&"reflect_office"), true),
		"The interior partitions keep their original glass")
	var north := _reflection_for(panes, &"office")
	var east := _reflection_for(panes, &"east_office")
	var pause := room.get_node("Studio/Pause") as MeshInstance3D
	var smoke := pause.get_active_material(1) as ShaderMaterial
	var tint := (pause.mesh.surface_get_material(1) as StandardMaterial3D).albedo_color
	check(pause.get_active_material(0) == pause.mesh.surface_get_material(0)
		and smoke != null and is_same(smoke.get_shader_parameter(&"smoke"), tint), "Keep the bronze and smoke tint")
	var west := _reflection_for(panes, &"office", smoke) if smoke else null
	check(north != null and east != null and west != null, "Bind a live office view to each wall")
	if north and east and west:
		var probe := room.get_node("Lighting/EastBay") as ReflectionProbe
		var batches := room.get_node("District").find_children("*", "MultiMeshInstance3D", false, false)
		check(not batches.is_empty(), "City geometry loaded")
		var mirrors := north.get_camera_3d().cull_mask | east.get_camera_3d().cull_mask | west.get_camera_3d().cull_mask
		for batch: MultiMeshInstance3D in batches:
			check(batch.layers == 1 << 5 and batch.layers & eye.cull_mask & probe.cull_mask
				and not batch.layers & mirrors, "City visible to player and probes only: " + batch.name)
		for side: int in [1, -1]:
			var facing := east if side == 1 else west
			var opposite := west if side == 1 else east
			var camera := facing.get_camera_3d()
			view.size = Vector2i(1600, 900)
			eye.position = Vector3(-6 + 20 * side, 1.6, -3)
			eye.rotation_degrees = Vector3(-5, -45 * side, 3)
			RenderingServer.frame_pre_draw.emit()
			check(facing.render_target_update_mode == SubViewport.UPDATE_ALWAYS
				and north.render_target_update_mode == SubViewport.UPDATE_ALWAYS
				and opposite.render_target_update_mode == SubViewport.UPDATE_DISABLED, "Only the two corner walls render")
			var wall_x := 18.0 if side == 1 else -29.475
			check(camera.global_position.is_equal_approx(Vector3(2 * wall_x - eye.position.x, 1.6, -3))
				and north.get_camera_3d().global_position.is_equal_approx(Vector3(eye.position.x, 1.6, -11)),
				"Reflect the same eye across each corner plane")
			check(camera.global_basis.z.is_equal_approx(eye.global_basis.z.bounce(Vector3.RIGHT))
				and camera.global_basis.x.is_equal_approx(-eye.global_basis.x.bounce(Vector3.RIGHT))
				and camera.fov == eye.fov and camera.keep_aspect == eye.keep_aspect, "Match side angle, roll and lens")
			check(facing.msaa_3d == Viewport.MSAA_4X and facing.use_hdr_2d and not facing.use_taa
				and camera.cull_mask & (panes.layers | pause.layers) == 0, "Match north quality without reflecting the windows")
			panes.hide()
			pause.hide()
			RenderingServer.frame_pre_draw.emit()
			check(facing.render_target_update_mode == SubViewport.UPDATE_DISABLED
				and north.render_target_update_mode == SubViewport.UPDATE_DISABLED, "Skip hidden cutaway glass")
			panes.show()
			pause.show()
			view.size = Vector2i(1280, 720)
			eye.position = Vector3(-6 - 20 * side, 1.6, 0)
			eye.rotation_degrees = Vector3(0, -90 * side, 0)
			RenderingServer.frame_pre_draw.emit()
			check(facing.render_target_update_mode == SubViewport.UPDATE_ALWAYS and facing.size == view.size
				and camera.global_position.is_equal_approx(Vector3(2 * wall_x - eye.position.x, 1.6, 0))
				and camera.is_position_in_frustum(Vector3(-6 - 23 * side, 1.6, 0)),
				"Resume at the new size and reflect the full room from the far end")
	graphics.select(previous)
	graphics.overrides.assign(overrides)
	view.free()


func test_window_reflections_skip_what_the_focused_monitor_hides() -> void:
	var view := SubViewport.new()
	view.size = Vector2i(2560, 1440)
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	var graphics := _session().graphics
	var previous := graphics.preset
	var overrides := graphics.overrides.duplicate()
	graphics.select("ultra")
	var room := Room.instantiate()
	view.add_child(room)
	var desk := Desk.instantiate() as Node3D
	room.get_node("desk_slot_reading_room").add_child(desk)
	var monitor := desk.get_node("monitor_surface") as MeshInstance3D
	var panes := room.get_node("Studio/Panorama") as MeshInstance3D
	var north := _reflection_for(panes, &"office")
	var masks := north.find_children("*", "MeshInstance3D", true, false)
	check(masks.size() == 1, "One mask for the north reflection")
	if masks.size() == 1:
		var mask := masks[0] as MeshInstance3D
		var eye := desk.get_node("focus_camera") as Camera3D
		eye.make_current()
		RenderingServer.frame_pre_draw.emit()
		check(not mask.visible, "No mask before a desk takes focus")
		graphics.focus_monitor(monitor)
		RenderingServer.frame_pre_draw.emit()
		var twin := north.get_camera_3d()
		check(mask.visible and mask.layers & twin.cull_mask, "Only the reflection draws the mask")
		for other: SubViewport in panes.find_children("*", "SubViewport", true, false):
			check(other == north or not mask.layers & other.get_camera_3d().cull_mask, "Hidden from the other walls")
		for camera: Node in [eye, desk.get_node("GlassProbe"), room.get_node("Lighting/Reading")]:
			var drawn: int = camera.get("cull_mask")
			check(not mask.layers & drawn, "Hidden from %s" % camera.name)
		check(mask.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			and mask.gi_mode == GeometryInstance3D.GI_MODE_DISABLED, "The mask never lights or shades the room")
		# Screen X is reversed in the mirror. The glass samples up to 1.3 texels away.
		var texel := Vector2(view.size) / Vector2(north.size)
		for from: Vector3 in [Vector3(0, 1.2, 0.65), Vector3(0.7, 1.5, 0.9), Vector3(-0.9, 1.6, 1.1)]:
			eye.position = from
			eye.look_at(monitor.global_position + Vector3(0.1, 0, 0))
			eye.fov = 80.0
			RenderingServer.frame_pre_draw.emit()
			var screen := (monitor.mesh as QuadMesh).size * 0.5
			var cover := (mask.mesh as QuadMesh).size * 0.5
			check(mask.visible, "Mask the monitor from %s" % from)
			for corner: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
				var glass := monitor.global_transform * Vector3(screen.x * corner.x, screen.y * corner.y, 0)
				var near := monitor.global_transform * Vector3(cover.x * corner.x, cover.y * corner.y, 0)
				var twin_corner := mask.global_transform * Vector3(-cover.x * corner.x, cover.y * corner.y, 0)
				check(twin_corner.is_equal_approx(Vector3(near.x, near.y, -14 - near.z)), "Mirror the monitor about z = -7")
				check((eye.unproject_position(glass) - eye.unproject_position(near)).length() > 1.3 * texel.x,
					"Stay inside the bezel at %s" % from)
		for from: Vector3 in [Vector3(0, 1.2, -0.8), Vector3(1.2, 1.2, 0.1), Vector3(0, 1.4, 2.6)]:
			eye.position = from
			RenderingServer.frame_pre_draw.emit()
			check(not mask.visible, "No mask from behind, edge on or far away: %s" % from)
		eye.position = Vector3(0, 1.2, 0.65)
		monitor.hide()
		RenderingServer.frame_pre_draw.emit()
		check(not mask.visible, "A hidden monitor hides nothing")
		monitor.show()
		RenderingServer.frame_pre_draw.emit()
		check(mask.visible, "The mask returns with the monitor")
		graphics.focus_monitor()
		RenderingServer.frame_pre_draw.emit()
		check(not mask.visible, "Leaving the desk removes the mask")
	graphics.select(previous)
	graphics.overrides.assign(overrides)
	view.free()
