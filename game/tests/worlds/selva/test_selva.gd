extends "res://tests/case.gd"

const WorldContract = preload("res://core/world_contract.gd")
const WorldLoader = preload("res://core/world_loader.gd")
const SessionState = preload("res://core/session.gd")
const Presets = preload("res://core/settings/presets.gd")
const AudioDirector = preload("res://core/audio/audio_director.gd")
const OfficeOverview = preload("res://core/interaction/office_overview.gd")
const Desktop = preload("res://core/interaction/desktop.gd")
const Pendant = preload("res://worlds/shared/pendant.gd")
const Jungle = preload("res://decor/jungle/jungle.gd")
const Atmosphere = preload("res://worlds/selva/atmosphere.gd")
const SelvaFloor = preload("res://worlds/selva/floor.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const Neon = preload("res://worlds/shared/workspace_neon.gd")


func test_selva_contract_profile_and_clearance() -> void:
	var path := "res://worlds/selva/selva.tscn"
	check(ResourceLoader.exists(path), "Selva scene exists")
	if not ResourceLoader.exists(path):
		return
	var tree := Engine.get_main_loop() as SceneTree
	var world := (load(path) as PackedScene).instantiate() as Node3D
	tree.root.add_child(world)

	var missing := WorldContract.validate(world)
	check(missing.is_empty(), "Selva satisfies WorldContract: %s" % [missing])
	check(WorldContract.is_playable(world), "Selva reports playable")

	var profile := WorldContract.profile_of(world)
	check(profile.id == &"selva", "Profile id is selva")
	check(profile.display_name == "Selva", "Profile display_name is Selva")
	check(profile.desk_scene != null, "Profile provides HeroDesk scene")
	check(profile.room_names == PackedStringArray(["River Hall", "Canopy Veranda", "Bamboo Study"]),
		"Profile room names match Selva zones")
	check(profile.sound_zones.size() >= 4, "Profile declares spatial sound zones")

	var plan := profile.floor_plan as SelvaFloor
	check(plan != null, "Profile provides SelvaFloor plan")
	if plan:
		check(SelvaFloor.STATIONS.size() == 12, "Selva defines 12 stations")
		check(plan.pr_boards().size() == 3, "Selva defines 3 PR boards")
		check(plan.surface(Vector3(0.0, 0.0, 2.0)) == "travertine", "Central runner is travertine")
		check(plan.surface(Vector3(6.0, 0.0, -2.0)) == "oak", "Teak decks map to oak footsteps")
		check(plan.surface(Vector3(-15.5, 0.0, -0.35)) == "rug", "Salon jute rug maps to rug footsteps")
		check(plan.room_at(Vector3(5.2, 0.0, -3.65)) == 0, "River Hall room_at")
		check(plan.room_at(Vector3(-5.4, 0.0, -3.65)) == 1, "Canopy Veranda room_at")
		check(plan.room_at(Vector3(-21.2, 0.0, -3.65)) == 2, "Bamboo Study room_at")
		check(not plan.glass_partitions().is_empty(), "Slatted bamboo screens registered")
		check(plan.doorway_wall(true).is_empty(), "Freestanding solid bookcase does not invent an inward doorway")
		check(not plan.doorway_wall(false).is_empty(), "Slatted screen doorway wall defined")
		var acoustics := plan.room_acoustics(Vector3(5.2, 0.0, -3.65))
		var wet: float = acoustics.get("wet_scale", 1.0)
		check(wet < 0.75, "Open-air pavilion acoustics stay gentle")

	var slots := world.find_children("desk_slot_*", "Node3D", true, false)
	check(slots.size() == 12, "Selva spawns 12 desk_slot_* anchors")
	for slot: Node in slots:
		var pendant_val: Variant = slot.get_meta(&"pendant", null)
		check(pendant_val is Pendant, "Each desk slot has a Pendant-typed lantern light")
		if pendant_val is Pendant:
			var p: Pendant = pendant_val
			check(p.get_child_count(true) > 0 and p.get_child(0, true) is MeshInstance3D,
				"Lantern pendant exposes halo core at child index 0")

	var jungle := world.get_node("Jungle") as Jungle
	check(jungle != null, "Selva mounts Jungle exterior")
	if jungle:
		check(jungle.get_clearance_violations().is_empty(), "Zero jungle clearance violations inside pavilion")

	var board_anchor := world.get_node("board") as Node3D
	var board_frame := world.get_node("Pavilion/BoardFrame") as MeshInstance3D
	var board_light := world.get_node("Lighting/Board") as SpotLight3D
	var board_cam := world.get_node("shot_board") as Camera3D
	check(is_zero_approx(board_anchor.position.x), "Selva board anchor centered at X=0")
	check(absf((board_frame.global_transform * board_frame.get_aabb()).get_center().x) < 0.05,
		"Selva BoardFrame monolith mesh centered at X=0")
	check(is_zero_approx(profile.board_approach.x), "Selva board approach centered at X=0")
	check(is_zero_approx(board_light.position.x), "Selva Board spotlight centered at X=0")
	check(is_zero_approx(board_cam.position.x), "Selva shot_board camera centered at X=0")
	if plan:
		var board_bounds := board_frame.global_transform * board_frame.get_aabb()
		var board_foot := Rect2(board_bounds.position.x, board_bounds.position.z, board_bounds.size.x, board_bounds.size.z)
		for polygon in plan.get_polygon_count():
			var corners := plan.get_polygon(polygon)
			var cell := Rect2(plan.vertices[corners[0]].x, plan.vertices[corners[0]].z, 0, 0)
			for corner in corners:
				cell = cell.expand(Vector2(plan.vertices[corner].x, plan.vertices[corner].z))
			check(not cell.intersects(board_foot), "Nobody walks into centered Selva BoardFrame")
		var map := NavigationServer3D.map_create()
		var region := NavigationServer3D.region_create()
		NavigationServer3D.map_set_use_async_iterations(map, false)
		NavigationServer3D.region_set_use_async_iterations(region, false)
		NavigationServer3D.region_set_map(region, map)
		NavigationServer3D.region_set_navigation_mesh(region, plan)
		NavigationServer3D.map_force_update(map)
		var route := NavigationServer3D.map_get_path(map, Vector3(0.0, 0.0, 1.5), profile.board_approach, true)
		var err := route[-1].distance_to(profile.board_approach) if not route.is_empty() else INF
		check(not route.is_empty() and err < 0.04, "Selva centered board approach reachable (err=%.4f)" % err)
		NavigationServer3D.free_rid(region)
		NavigationServer3D.free_rid(map)

	world.free()


func test_selva_river_and_contact_shading_follow_live_graphics() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var graphics := (tree.root.get_node("Session") as SessionState).graphics
	var previous := graphics.preset
	var overrides := graphics.overrides.duplicate()
	var scale_before := graphics.render_scale
	var view := SubViewport.new()
	tree.root.add_child(view)
	graphics.select("ultra")
	var world := (load("res://worlds/selva/selva.tscn") as PackedScene).instantiate()
	view.add_child(world)
	var river := world.get_node("Jungle/RiverWater") as MeshInstance3D
	var water := river.get_active_material(0) as ShaderMaterial
	for enabled: bool in [false, true]:
		graphics.overrides["ssr"] = enabled
		graphics.apply(view, null)
		check(is_same(water.get_shader_parameter(&"reflections"), enabled),
			"River follows the live Reflections setting when set to %s" % enabled)
	_check_contact_presets(world, view, graphics)
	graphics.select(previous)
	graphics.set_render_scale(scale_before)
	graphics.overrides.assign(overrides)
	graphics.apply(view, null)
	view.free()


func _check_contact_presets(world: Node, view: SubViewport, graphics: Presets) -> void:
	var sky := Atmosphere.new()
	world.add_child(sky)
	var room := (world.get_node("WorldEnvironment") as WorldEnvironment).environment
	var salon := world.get_node("Lighting/Salon") as SpotLight3D
	for preset: String in ["ultra", "low", "medium", "high"]:
		graphics.select(preset)
		graphics.apply(view, room)
		sky.capture(12.0, &"clear", true)
		var effects := preset in ["high", "ultra"]
		check(room.ssao_enabled == effects and room.ssil_enabled == effects, "%s keeps its screen effects" % preset)
		if effects:
			check(room.ssao_light_affect > 0.0 and room.ssao_radius < 0.4, "Short-range occlusion reaches directly lit feet")
		check(salon.shadow_enabled == (preset != "low"), "Salon respects the %s shadow budget" % preset)
		check((salon.light_size > 0.0) == (preset == "ultra"), "Only Ultra softens the tabletop silhouette with PCSS")


func test_selva_real_poly_haven_pbr_bindings() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var world := (load("res://worlds/selva/selva.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(world)

	var expected_pavilion := {
		"Deck": "res://decor/finishes/teak.tres",
		"Lanterns": "res://decor/finishes/rattan.tres",
		"Rugs": "res://decor/finishes/jute_rug.tres",
		"Columns": "res://decor/finishes/mossy_rock.tres",
	}
	for part_name: String in expected_pavilion:
		var mi := world.get_node_or_null("Pavilion/" + part_name) as MeshInstance3D
		check(mi != null, "Pavilion has %s" % part_name)
		if mi and mi.mesh:
			var found := false
			for s in mi.mesh.get_surface_count():
				var mat := mi.get_active_material(s)
				if mat and mat.resource_path == expected_pavilion[part_name]:
					found = true
					break
			check(found, "Pavilion/%s binds real Poly Haven finish %s" % [part_name, expected_pavilion[part_name]])

	var jungle := world.get_node("Jungle") as Jungle
	var rock_tex: bool = jungle._rock_mat.get_shader_parameter(&"use_textures") == true
	var rock_ao: bool = jungle._rock_mat.get_shader_parameter(&"use_ao") == true
	var terr_tex: bool = jungle._terrain_mat.get_shader_parameter(&"use_textures") == true
	var terr_ao: bool = jungle._terrain_mat.get_shader_parameter(&"use_ao") == true
	check(rock_tex, "Jungle rock binds real Poly Haven textures")
	check(rock_ao, "Jungle rock binds real Poly Haven AO")
	check(terr_tex, "Jungle terrain binds real Poly Haven textures")
	check(terr_ao, "Jungle terrain binds real Poly Haven AO")
	check(jungle._bark_textured, "Jungle bark binds real Poly Haven textures")
	check(jungle._bark_mat.albedo_texture != null and jungle._bark_mat.normal_texture != null,
		"Jungle bark has real albedo and normal maps")

	world.free()


func test_selva_lightmap_bakes_self_contained_and_valid() -> void:
	var room := (load("res://worlds/selva/selva.tscn") as PackedScene).instantiate() as Node3D
	var gi := room.get_node("NightGI") as LightmapGI
	check(gi != null and gi.light_data != null, "Selva NightGI mounts night.lmbake")

	var uids: Dictionary[int, String] = {}
	for name: String in ["night", "day"]:
		var path := "res://worlds/selva/%s.lmbake" % name
		check(ResourceLoader.exists(path), "Lightmap bake exists: %s" % path)
		var deps := ResourceLoader.get_dependencies(path)
		check(deps.is_empty(), "%s has zero external dependencies: %s" % [path, deps])
		var bake := load(path) as LightmapGIData
		check(bake != null, "%s loads as LightmapGIData" % path)
		if bake:
			check(bake.get_user_count() > 0, "%s has baked mesh users" % path)
			check(not bake.lightmap_textures.is_empty(), "%s has embedded lightmap_textures" % path)
			if name == "day":
				check(not bake.shadowmask_textures.is_empty(), "day.lmbake has embedded shadowmask_textures")
			# Headless Godot drops probe data. With a renderer, catch collapsed
			# probes before they overlight the dynamic cushions in both lounges.
			if DisplayServer.get_name() != "headless":
				var points := RenderingServer.lightmap_get_probe_capture_points(bake.get_rid())
				var lighting := room.get_node("Lighting") as Node3D
				var to_gi := gi.transform.affine_inverse() * lighting.transform
				for probe in lighting.get_children():
					if probe is LightmapProbe:
						var expected := to_gi * (probe as LightmapProbe).position
						check(points.count(expected) == 1, "%s has one probe at %s" % [name, probe.name])
			for idx in bake.get_user_count():
				var up := bake.get_user_path(idx)
				check(gi.get_node_or_null(up) is MeshInstance3D, "%s user path valid: %s" % [name, up])
		if FileAccess.file_exists("res://.godot/uid_cache.bin") or not OS.has_feature("editor"):
			var uid := ResourceLoader.get_resource_uid(path)
			check(uid != ResourceUID.INVALID_ID and not uids.has(uid), "Unique valid UID for %s" % name)
			uids[uid] = name

	room.free()


func test_selva_deck_bounce_tracks_daylight_without_relighting_the_valley() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var world := (load("res://worlds/selva/selva.tscn") as PackedScene).instantiate()
	tree.root.add_child(world)
	var sky := Atmosphere.new()
	world.add_child(sky)
	var gi := world.get_node("NightGI") as LightmapGI
	var room := world.get_node("WorldEnvironment") as WorldEnvironment
	sky.capture(12.0, &"clear", true)
	var exposure := room.camera_attributes.exposure_multiplier
	var fills := sky.find_children("*", "SpotLight3D", true, false)
	check(not fills.is_empty(), "Daylight returns from the deck to the shaded timber")
	var roof := world.get_node("Pavilion/RoofSoffit") as MeshInstance3D
	var olive := world.get_node("SalonOlive") as MeshInstance3D
	var clear := 0.0
	for fill: SpotLight3D in fills:
		check(fill.visible and fill.light_energy > 0.0 and fill.position.y <= 0.0, "Light comes from the deck")
		check((-fill.basis.z).is_equal_approx(Vector3.UP) and fill.spot_angle < 90.0, "Avoid grazing light across floor seams")
		check(fill.light_cull_mask & roof.layers and fill.light_cull_mask & olive.layers, "Bounce reaches baked and dynamic surfaces")
		check(not (fill.light_cull_mask & Jungle.JUNGLE_LAYER), "Bounce stays indoors")
		check(not fill.shadow_enabled and is_zero_approx(fill.light_specular) and is_zero_approx(fill.light_volumetric_fog_energy),
			"Diffuse return adds no second shadow, highlight or fog shaft")
		clear += fill.light_energy
	sky.capture(12.0, &"rain", true)
	var rainy := 0.0
	for fill: SpotLight3D in fills:
		rainy += fill.light_energy
	check(rainy > 0.0 and rainy < clear, "Rain softens the return without losing roof detail")
	check(is_equal_approx(room.camera_attributes.exposure_multiplier, exposure), "Clouds do not boost camera exposure")
	sky.capture(23.0, &"clear", true)
	check(gi.shadowmask_mode == LightmapGIData.SHADOWMASK_MODE_NONE, "No solar mask at night")
	for fill: SpotLight3D in fills:
		check(not fill.visible, "Night relies on the house lights and night bake")
	sky.capture(12.0, &"clear", true)
	check(gi.shadowmask_mode == LightmapGIData.SHADOWMASK_MODE_OVERLAY, "Day restores the solar mask")
	for fill: SpotLight3D in fills:
		check(fill.visible, "Daylight returns after night")
	world.free()


func test_selva_loader_desktop_overview_audio_and_transitions() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := tree.root.get_node("Session") as SessionState
	var prior_reduced := session.reduced_motion
	var prior_preset := session.graphics.preset
	session.reduced_motion = true

	var loader := WorldLoader.new()
	tree.root.add_child(loader)
	loader.switch_to(&"selva")

	var world := loader.world
	check(world != null and world.name == &"Selva", "WorldLoader switches cleanly to Selva")
	check(loader.binder != null and loader.binder.stations.size() == 12, "DeskBinder binds all 12 Selva stations")
	check(loader.binder.board.is_inside_tree() and loader.binder.rack.is_inside_tree(),
		"DeskBinder mounts OperationsBoard and HelperRack in Selva")
	check(loader.binder.pr_boards.boards.size() == 3, "DeskBinder mounts all 3 PR boards in Selva")

	var atmo := world.get_node("Atmosphere") as Atmosphere
	check(atmo != null, "WorldLoader mounts Selva Atmosphere")

	# Test Desktop controls + AudioDirector integration.
	var settings := CanvasLayer.new()
	settings.visible = false
	world.add_child(settings)
	var desktop := Desktop.new()
	world.add_child(desktop)
	var eye := loader.user.get_child(0) as Camera3D
	desktop.setup(world, loader.user, settings, loader.binder)
	check(desktop.audio != null, "Desktop mounts AudioDirector on Selva")
	var audio := desktop.audio as AudioDirector
	check(audio.zone_send_at(Vector3(0.0, 1.65, 3.5)) > 0.0, "Lobby sound zone active")
	check(audio.find_child("selva_waterfall", true, false) != null, "Spatial waterfall stem mounted")
	check(audio.find_child("selva_river*", true, false) != null, "Spatial river bed mounted")
	_check_canopy(audio, atmo)
	check(audio.find_child("selva_rain_roof*", true, false) != null, "Spatial rain roof bed mounted")

	# Exercise OfficeOverview cutaway & full visibility restoration.
	var roof := world.get_node("Pavilion/RoofSoffit") as GeometryInstance3D
	var shingles := world.get_node("Pavilion/RoofShingles") as GeometryInstance3D
	var lanterns := world.get_node("Pavilion/Lanterns") as GeometryInstance3D
	var sign1 := world.get_node("room_sign_1") as GeometryInstance3D
	var overview := OfficeOverview.new()
	world.add_child(overview)
	overview.open(loader.binder, eye)
	overview.advance(1.0)
	check(overview.visible, "OfficeOverview opens on Selva")
	check(not roof.visible and not shingles.visible and not lanterns.visible and not sign1.visible,
		"Cutaway hides Selva roof, shingles, lanterns, and room signs")
	check(overview.desks._headers.size() == 3, "OfficeOverview displays all 3 Selva zone headers")
	overview.close()
	check(roof.visible and shingles.visible and lanterns.visible and sign1.visible,
		"Closing OfficeOverview restores Selva roof, lanterns, and signs")
	check(is_zero_approx(roof.transparency) and is_zero_approx(lanterns.transparency),
		"Closing OfficeOverview restores exact transparency")
	overview.free()

	# Exercise day / golden-hour / night / rain / low-detail / reduced-motion transitions.
	var curtain := world.get_node("RainCurtain") as MeshInstance3D
	var gi := world.get_node("NightGI") as LightmapGI
	var moon := world.get_node("Lighting/Moon") as SpotLight3D
	var salon := world.get_node("Lighting/Salon") as SpotLight3D

	atmo.capture(10.5, &"clear", false)
	check(not curtain.visible, "Rain curtain hidden on clear morning")
	check(gi.light_data == Atmosphere.DAY, "Daytime swaps to day.lmbake")
	var salon_clear := salon.light_energy
	# Live overcast shift without re-initializing must update daytime accent fills.
	atmo.weather.set_state(&"overcast", 0.0)
	atmo._apply(false)
	check(salon.light_energy > salon_clear, "Daytime accent fill lifts under overcast clouds")
	audio._process(0.05)

	atmo.capture(17.5, &"clear", false)
	check(atmo.clock.daylight > 0.0 and not curtain.visible, "Golden hour transition succeeds")

	atmo.capture(22.5, &"clear", false)
	check(atmo.clock.night and gi.light_data != Atmosphere.DAY, "Nighttime swaps to night.lmbake")
	var moon_clear := moon.light_energy
	check(moon.visible and moon_clear > 1.0, "Moon shines on clear night")
	# Cloud cover at night keeps house == 1.0, yet Moon must still dim cleanly.
	atmo.weather.set_state(&"rain", 0.0)
	atmo._apply(false)
	check(moon.light_energy < moon_clear * 0.3, "Moon dims under heavy cloud at night even while house stays 1.0")
	atmo.weather.set_state(&"clear", 0.0)
	atmo._apply(false)
	check(is_equal_approx(moon.light_energy, moon_clear), "Moon recovers when night clouds clear")
	# Entering cutaway at night keeps house == 1.0, yet Moon must turn off cleanly.
	atmo.cutaway(1.0)
	check(not moon.visible and is_zero_approx(moon.light_energy), "Moon disables in cutaway at night")
	atmo.cutaway(0.0)
	check(moon.visible and is_equal_approx(moon.light_energy, moon_clear), "Moon restores on leaving cutaway")
	audio._process(0.05)

	# RainCurtain visibility stays owned by Atmosphere even when weather changes mid-cutaway.
	atmo.capture(14.0, &"clear", false)
	check(not curtain.visible, "Rain curtain hidden before cutaway")
	atmo.cutaway(1.0)
	atmo.weather.set_state(&"rain", 0.0)
	atmo._apply(false)
	check(not curtain.visible, "Rain curtain stays hidden while cutaway is active even if rain starts")
	atmo.cutaway(0.0)
	check(curtain.visible, "Rain curtain appears cleanly when leaving cutaway into rain")
	atmo.cutaway(1.0)
	check(not curtain.visible, "Rain curtain hides again when re-entering cutaway")
	atmo.weather.set_state(&"clear", 0.0)
	atmo._apply(false)
	atmo.cutaway(0.0)
	check(not curtain.visible, "Rain curtain stays hidden when leaving cutaway after rain cleared")

	atmo.capture(14.0, &"rain", true)
	check(curtain.visible, "Rain curtain visible during tropical rain")
	atmo.weather.reduce_flashes = true
	audio._process(0.05)
	atmo.capture(14.0, &"clear", false)
	check(not curtain.visible, "Rain curtain hides when weather clears")

	session.graphics.select("low")
	session.graphics.applied.emit("low")
	var jungle := world.get_node("Jungle") as Jungle
	check(jungle._low_detail, "Low preset propagates to Jungle")
	session.graphics.select(prior_preset)
	session.graphics.applied.emit(prior_preset)

	session.reduced_motion = prior_reduced
	desktop.free()
	loader.free()


func test_selva_workspace_neon_signs_and_cutaway() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := SessionState.new()
	var world := (load("res://worlds/selva/selva.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(world)
	var atmo: Node = world.call(&"create_atmosphere")
	atmo.name = "Atmosphere"
	world.add_child(atmo)
	var camera := Camera3D.new()
	world.add_child(camera)
	var binder := Binder.new()
	world.add_child(binder)
	binder.mount(session, world, "")

	check(binder.neon_signs.size() == 3, "Selva mounts all 3 workspace neon signs")
	var faces: Array[MeshInstance3D] = []
	var washes: Array[OmniLight3D] = []
	var energies: Array[float] = []
	for neon in binder.neon_signs:
		check(neon is Neon, "Selva neon uses shared WorkspaceNeon")
		check(not neon.visible, "Vacant Selva neon starts hidden")
		check(absf(neon.position.x) > 4.0, "Selva neon stays clear of central waterfall vista")
		var neon_faces := neon.find_children("*", "MeshInstance3D", true, false)
		var neon_washes := neon.find_children("*", "OmniLight3D", true, false)
		check(neon_faces.size() == 1 and neon_washes.size() == 1, "One face and one wash per Selva neon")
		if neon_faces.size() == 1 and neon_washes.size() == 1:
			var face := neon_faces[0] as MeshInstance3D
			var wash := neon_washes[0] as OmniLight3D
			check(face.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "Selva neon face casts no shadows")
			check(not wash.shadow_enabled and wash.light_bake_mode == Light3D.BAKE_DISABLED, "Selva neon wash is local and shadowless")
			faces.append(face)
			washes.append(wash)
			energies.append(wash.light_energy)

	var agents := {
		"a": {"key": "a", "machineId": "pc", "workspaceId": "w1", "workspaceLabel": "Ovis World"},
		"b": {"key": "b", "machineId": "pc", "workspaceId": "w2", "workspaceLabel": "Selva"},
	}
	session.mirror.apply({"type": "world.snapshot", "rev": 1, "agents": agents, "machines": {"pc": {"name": "Studio"}}})
	var expected_initial := ["Ovis World", "Selva", ""]
	for i in 3:
		var title: String = expected_initial[i]
		var labels := binder.neon_signs[i].find_children("*", "Label", true, false)
		check(labels.size() == 1 and (labels[0] as Label).text == title, "Selva neon %d inscription: %s" % [i + 1, title])
		check(binder.neon_signs[i].visible == (not title.is_empty()), "Selva neon %d visibility matches occupancy" % (i + 1))

	var cutaway: RefCounted = world.call(&"create_cutaway", binder)
	cutaway.call(&"reveal", camera, 0.5)
	for i in 3:
		check(is_equal_approx(faces[i].transparency, 0.5), "Selva cutaway half-fades neon %d face" % (i + 1))
		check(energies[i] > 0.0 and is_equal_approx(washes[i].light_energy, energies[i] * 0.5),
			"Selva cutaway half-fades neon %d wash" % (i + 1))

	cutaway.call(&"reveal", camera, 1.0)
	for i in 3:
		check(not faces[i].is_visible_in_tree(), "Selva cutaway hides neon %d face" % (i + 1))
		check(not washes[i].is_visible_in_tree() and is_zero_approx(washes[i].light_energy),
			"Selva cutaway extinguishes neon %d wash" % (i + 1))

	# Painting a newly occupied room mid-cutaway must not leak floating neon into overview.
	world.call(&"paint_room_decorations", 0, "")
	world.call(&"paint_room_decorations", 2, "Canopy")
	for i in 3:
		check(not faces[i].is_visible_in_tree(), "Mid-cutaway paint stays hidden on neon %d" % (i + 1))
		check(not washes[i].is_visible_in_tree(), "Mid-cutaway paint keeps wash hidden on neon %d" % (i + 1))

	cutaway.call(&"restore", camera)
	var expected_after := ["", "Selva", "Canopy"]
	for i in 3:
		var title: String = expected_after[i]
		var occupied := not title.is_empty()
		var labels := binder.neon_signs[i].find_children("*", "Label", true, false)
		check(labels.size() == 1 and (labels[0] as Label).text == title, "Restored neon %d text: %s" % [i + 1, title])
		check(faces[i].is_visible_in_tree() == occupied and is_zero_approx(faces[i].transparency),
			"Restored neon %d face visibility & opacity" % (i + 1))
		check(washes[i].is_visible_in_tree() == occupied and is_equal_approx(washes[i].light_energy, energies[i]),
			"Restored neon %d wash visibility & energy" % (i + 1))

	session.mirror.apply({"type": "world.snapshot", "rev": 2, "agents": {}, "machines": {"pc": {"name": "Studio"}}})
	for i in 3:
		check(not binder.neon_signs[i].visible and not washes[i].is_visible_in_tree(),
			"Clearing workspaces hides Selva neon %d" % (i + 1))

	world.free()
	session.free()


func test_selva_room_signs_placement_double_sided_and_cutaway() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := tree.root.get_node("Session") as SessionState
	var prior_reduced := session.reduced_motion
	session.reduced_motion = true

	var loader := WorldLoader.new()
	tree.root.add_child(loader)
	loader.switch_to(&"selva")

	var world := loader.world
	var eye := loader.user.get_child(0) as Camera3D
	var expected_facings: Array[Vector3] = [Vector3.LEFT, Vector3.RIGHT, Vector3.RIGHT]
	var signs: Array[Label3D] = []
	var backs: Array[Label3D] = []
	var backlights: Array[MeshInstance3D] = []

	for index in range(1, 4):
		var sign := world.get_node_or_null("room_sign_%d" % index) as Label3D
		check(sign != null, "Selva has room_sign_%d" % index)
		if not sign:
			continue
		signs.append(sign)
		check(is_equal_approx(sign.position.y, 2.42), "Selva room_sign_%d at y=2.42" % index)
		check(sign.global_transform.basis.z.is_equal_approx(expected_facings[index - 1]),
			"Selva room_sign_%d faces approach walkway" % index)

		var child_labels := sign.find_children("*", "Label3D", true, false)
		check(child_labels.size() == 1 and child_labels[0].name == &"BackInscription",
			"Selva room_sign_%d has only BackInscription mirror" % index)
		var back := sign.get_node_or_null("BackInscription") as Label3D
		var light_front := sign.get_node_or_null("Backlight") as MeshInstance3D
		var light_back := sign.get_node_or_null("BacklightBack") as MeshInstance3D
		check(back != null and back.position.is_equal_approx(Vector3(0, 0, -0.092)) and
			back.basis.z.is_equal_approx(Vector3.FORWARD) and back.text == sign.text,
			"Selva room_sign_%d BackInscription mirrors front" % index)
		check(light_front != null and light_back != null and
			light_back.position.is_equal_approx(Vector3(0, 0, -0.078)),
			"Selva room_sign_%d has both Backlight and BacklightBack" % index)
		if back:
			backs.append(back)
		if light_front:
			backlights.append(light_front)
		if light_back:
			backlights.append(light_back)

		var bounds := AABB()
		for part: MeshInstance3D in sign.find_children("*", "MeshInstance3D", true, false):
			var box := part.global_transform * part.get_aabb()
			bounds = bounds.merge(box) if bounds.has_volume() else box
		check(bounds.position.x > 2.85 or bounds.end.x < -2.85,
			"Selva room_sign_%d stays clear of central X in [-2.85, 2.85] waterfall vista" % index)

	var overview := OfficeOverview.new()
	world.add_child(overview)
	overview.open(loader.binder, eye)
	overview.advance(1.0)
	for sign in signs:
		check(not sign.is_visible_in_tree(), "OfficeOverview cutaway hides %s" % sign.name)
	for back in backs:
		check(not back.is_visible_in_tree(), "OfficeOverview cutaway hides %s BackInscription" % back.get_parent().name)
	for light in backlights:
		check(not light.is_visible_in_tree(), "OfficeOverview cutaway hides %s/%s" % [light.get_parent().name, light.name])
	overview.close()
	for sign in signs:
		check(sign.is_visible_in_tree() and is_zero_approx(sign.transparency),
			"Closing OfficeOverview restores %s" % sign.name)
	for back in backs:
		check(back.is_visible_in_tree() and is_zero_approx(back.transparency),
			"Closing OfficeOverview restores %s BackInscription" % back.get_parent().name)
	for light in backlights:
		check(light.is_visible_in_tree() and is_zero_approx(light.transparency),
			"Closing OfficeOverview restores %s/%s" % [light.get_parent().name, light.name])
	overview.free()

	session.reduced_motion = prior_reduced
	loader.free()


func _check_canopy(audio: AudioDirector, atmo: Atmosphere) -> void:
	var day := audio.get_node_or_null("selva_jungle_day") as AudioStreamPlayer3D
	var birds := audio.get_node_or_null("selva_birds") as AudioStreamPlayer3D
	var night := audio.get_node_or_null("selva_jungle_night") as AudioStreamPlayer3D
	var wind := audio.get_node_or_null("selva_wind") as AudioStreamPlayer3D
	var thunder := audio.get_node_or_null("selva_thunder") as AudioStreamPlayer3D
	check(thunder != null and thunder.stream is AudioStreamWAV, "Lightning has a dedicated thunder cue")
	check(day and birds and night and wind, "Day birds, night forest and wind have spatial sources")
	if not (day and birds and night and wind):
		return
	check(day.position.x < 0 and birds.position.x > 0, "Bird calls come from different trees")
	for source: AudioStreamPlayer3D in [day, birds, night, wind]:
		check(source.bus == &"Ambience" and source.stream is AudioStreamOggVorbis and (source.stream as AudioStreamOggVorbis).loop,
			"Canopy loops retain detail and duck under speech")
		check(audio.find_children(str(source.name) + "*", "AudioStreamPlayer3D", true, false).size() == 1,
			"Canopy calls have no delayed copies")
	atmo.clock.set_override(12.0)
	atmo.weather.rain = 0.0
	audio._process(0.0)
	check(day.volume_linear > 0 and birds.volume_linear > 0 and is_zero_approx(night.volume_linear),
		"Daytime brings out the birds")
	var dry_birds := birds.volume_linear
	var dry_wind := wind.volume_linear
	atmo.weather.rain = 1.0
	audio._process(0.0)
	check(birds.volume_linear < dry_birds and wind.volume_linear > dry_wind and dry_wind > 0,
		"Wind rises and the birds recede in rain")
	atmo.clock.set_override(0.0)
	audio._process(0.0)
	check(is_zero_approx(day.volume_linear) and is_zero_approx(birds.volume_linear) and night.volume_linear > 0,
		"Night forest replaces both bird calls")
