extends "res://tests/case.gd"

const WorldContract = preload("res://core/world_contract.gd")
const WorldProfile = preload("res://worlds/shared/world_profile.gd")
const FloorPlan = preload("res://worlds/shared/floor_plan.gd")
const Loader = preload("res://core/world_loader.gd")
const Desktop = preload("res://core/interaction/desktop.gd")
const GraphicsCard = preload("res://core/settings/graphics_card.gd")
const Comfort = preload("res://core/settings/comfort.gd")
const Occlusion = preload("res://core/audio/occlusion.gd")
const SessionState = preload("res://core/session.gd")
const Weather = preload("res://worlds/shared/weather.gd")
const TimeOfDay = preload("res://worlds/shared/time_of_day.gd")


class FloorA extends FloorPlan:
	const WALLS: Array[Rect2] = [Rect2(-0.5, -4.0, 1.0, 8.0)]

	func _init() -> void:
		build_navmesh(Vector2(-8.0, 8.0), Vector2(-6.0, 6.0), [], WALLS, [Vector3(4.0, 0.0, -2.0)], [])

	func room_at(point: Vector3) -> int:
		return 0 if point.x >= 0.0 else 1

	func opaque_partitions() -> Array[Rect2]:
		return WALLS


class FloorB extends FloorPlan:
	const WALLS: Array[Rect2] = [Rect2(-6.0, -0.5, 12.0, 1.0)]

	func _init() -> void:
		build_navmesh(Vector2(-8.0, 8.0), Vector2(-6.0, 6.0), [], WALLS, [Vector3(-3.0, 0.0, -3.0)], [])

	func room_at(point: Vector3) -> int:
		return 0 if point.z >= 0.0 else 1

	func opaque_partitions() -> Array[Rect2]:
		return WALLS


class StubAtmosphere extends Node:
	var weather := Weather.new(7)
	var clock := TimeOfDay.new()

	func _init() -> void:
		name = "Atmosphere"


class SynthWorldA extends Node3D:
	var _profile: WorldProfile

	func _init() -> void:
		for anchor_name: String in ["arrival", "board", "rack", "desk_slot_01", "sound_zone_main"]:
			var marker := Marker3D.new()
			marker.name = anchor_name
			add_child(marker)
		(get_node("arrival") as Node3D).position = Vector3(1.0, 0.0, 4.0)
		(get_node("desk_slot_01") as Node3D).position = Vector3(4.0, 0.0, -2.0)
		(get_node("board") as Node3D).position = Vector3(0.0, 1.5, -3.0)
		(get_node("rack") as Node3D).position = Vector3(-3.0, 0.0, 3.0)
		var shot := Camera3D.new()
		shot.name = "shot_arrival"
		add_child(shot)
		var env := WorldEnvironment.new()
		env.name = "WorldEnvironment"
		env.environment = Environment.new()
		add_child(env)

	func set_time_weather(_hour: float, _weather: StringName) -> void:
		pass

	func create_atmosphere() -> Node:
		return StubAtmosphere.new()

	func world_profile() -> WorldProfile:
		if _profile:
			return _profile
		_profile = WorldProfile.new()
		_profile.id = &"synth_a"
		_profile.display_name = "Synth Alpha"
		_profile.playable = true
		_profile.floor_plan = FloorA.new()
		_profile.room_names = PackedStringArray(["East", "West"])
		_profile.sound_zones = [
			{"anchor": "sound_zone_main", "size": Vector3(6, 4, 6), "send": 0.18},
		]
		return _profile


class SynthWorldB extends Node3D:
	var _profile: WorldProfile

	func _init() -> void:
		for anchor_name: String in ["arrival", "board", "rack", "desk_slot_01", "sound_zone_main"]:
			var marker := Marker3D.new()
			marker.name = anchor_name
			add_child(marker)
		(get_node("arrival") as Node3D).position = Vector3(-2.0, 0.0, 3.0)
		(get_node("desk_slot_01") as Node3D).position = Vector3(-3.0, 0.0, -3.0)
		(get_node("board") as Node3D).position = Vector3(0.0, 1.5, -3.5)
		(get_node("rack") as Node3D).position = Vector3(3.0, 0.0, 3.0)
		var shot := Camera3D.new()
		shot.name = "shot_arrival"
		add_child(shot)
		var env := WorldEnvironment.new()
		env.name = "WorldEnvironment"
		env.environment = Environment.new()
		add_child(env)

	func set_time_weather(_hour: float, _weather: StringName) -> void:
		pass

	func create_atmosphere() -> Node:
		return StubAtmosphere.new()

	func world_profile() -> WorldProfile:
		if _profile:
			return _profile
		_profile = WorldProfile.new()
		_profile.id = &"synth_b"
		_profile.display_name = "Synth Beta"
		_profile.playable = true
		_profile.floor_plan = FloorB.new()
		_profile.room_names = PackedStringArray(["North", "South"])
		_profile.sound_zones = [
			{"anchor": "sound_zone_main", "size": Vector3(6, 4, 6), "send": 0.31},
		]
		return _profile


static func _pack_world(node: Node3D, path: String) -> PackedScene:
	var scene := PackedScene.new()
	scene.pack(node)
	node.free()
	scene.take_over_path(path)
	return scene


static func _write_temp_world(base_dir: String, id: String, display_name: String, playable: bool, valid := true) -> void:
	var dir_path := "%s/%s" % [base_dir, id]
	DirAccess.make_dir_recursive_absolute(dir_path)
	var script_path := "%s/%s.gd" % [dir_path, id]
	var scene_path := "%s/%s.tscn" % [dir_path, id]
	var script_lines := PackedStringArray([
		"extends Node3D",
		'const WorldProfile = preload("res://worlds/shared/world_profile.gd")',
		"func set_time_weather(_h: float, _w: StringName) -> void:",
		"\tpass",
		"func world_profile() -> WorldProfile:",
		"\tvar p := WorldProfile.new()",
		'\tp.id = &"%s"' % id,
		'\tp.display_name = "%s"' % display_name,
		"\tp.playable = %s" % ("true" if playable else "false"),
		"\treturn p",
	])
	var sf := FileAccess.open(script_path, FileAccess.WRITE)
	sf.store_string("\n".join(script_lines) + "\n")
	sf.close()
	var scene_lines := PackedStringArray([
		"[gd_scene format=3]",
		"[ext_resource type=\"Script\" path=\"%s\" id=\"1\"]" % script_path,
		"[node name=\"Root\" type=\"Node3D\"]",
		"script = ExtResource(\"1\")",
	])
	if valid:
		scene_lines.append_array(PackedStringArray([
			"[node name=\"arrival\" type=\"Marker3D\" parent=\".\"]",
			"[node name=\"board\" type=\"Marker3D\" parent=\".\"]",
			"[node name=\"rack\" type=\"Marker3D\" parent=\".\"]",
			"[node name=\"desk_slot_01\" type=\"Marker3D\" parent=\".\"]",
			"[node name=\"sound_zone_main\" type=\"Marker3D\" parent=\".\"]",
			"[node name=\"shot_arrival\" type=\"Camera3D\" parent=\".\"]",
		]))
	var tf := FileAccess.open(scene_path, FileAccess.WRITE)
	tf.store_string("\n".join(scene_lines) + "\n")
	tf.close()


static func _remove_dir_recursive(path: String) -> void:
	var dir := DirAccess.open(path)
	if not dir:
		return
	for file: String in dir.get_files():
		DirAccess.remove_absolute(path.path_join(file))
	for sub: String in dir.get_directories():
		_remove_dir_recursive(path.path_join(sub))
	DirAccess.remove_absolute(path)


func test_discover_worlds_finds_playable_worlds_and_skips_non_playable() -> void:
	WorldContract.clear_discovery_cache()
	var real_worlds := WorldContract.discover_worlds("res://worlds", true)
	var real_ids := real_worlds.map(func(entry: Dictionary) -> StringName: return entry["id"])
	check(real_ids.has(&"meridian"), "discovers meridian in res://worlds")
	check(not real_ids.has(&"shared"), "skips shared directory")
	check(not real_ids.has(&"testbench"), "skips non-playable testbench")
	var first: Dictionary = real_worlds[0]
	check(StringName(str(first["id"])) == &"meridian" and str(first["name"]) == "Meridian",
		"meridian sorts first with display name")

	var temp_dir := "user://test-discover-%d" % Time.get_ticks_usec()
	_write_temp_world(temp_dir, "zeta", "Zeta", true, true)
	_write_temp_world(temp_dir, "alpha", "Alpha", true, true)
	_write_temp_world(temp_dir, "meridian", "Meridian", true, true)
	_write_temp_world(temp_dir, "testbench", "Test Bench", false, true)
	_write_temp_world(temp_dir, "broken", "Broken", true, false)
	DirAccess.make_dir_recursive_absolute(temp_dir.path_join("shared"))

	var discovered := WorldContract.discover_worlds(temp_dir)
	var ids := discovered.map(func(entry: Dictionary) -> StringName: return entry["id"])
	var names := discovered.map(func(entry: Dictionary) -> String: return entry["name"])
	check(ids == [&"meridian", &"alpha", &"zeta"],
		"sorts meridian first then alphabetical playable worlds: %s" % [ids])
	check(names == ["Meridian", "Alpha", "Zeta"], "preserves display names: %s" % [names])
	_remove_dir_recursive(temp_dir)


func test_boot_uses_saved_playable_world_and_falls_back_when_missing() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := tree.root.get_node("Session") as SessionState
	var saved_comfort := session.comfort
	var saved_reduced := session.reduced_motion
	var cfg_path := "user://boot-world-%d.cfg" % Time.get_ticks_usec()
	session.comfort = Comfort.new(cfg_path)
	session.reduced_motion = true

	var scene_a := _pack_world(SynthWorldA.new(), "res://worlds/synth_a/synth_a.tscn")
	var scene_b := _pack_world(SynthWorldB.new(), "res://worlds/synth_b/synth_b.tscn")
	check(scene_a != null and scene_b != null, "packed synthetic worlds")

	# Boot into saved playable world.
	session.comfort.set_world("synth_b")
	var loader := Loader.new()
	loader.initial_world = &"synth_a"
	tree.root.add_child(loader)
	check(loader.current_world_id == &"synth_b", "boots directly into saved playable world")
	check(WorldContract.profile_of(loader.world).display_name == "Synth Beta", "loaded saved world profile")
	loader.free()

	# Fall back when saved world does not exist.
	session.comfort.set_world("does_not_exist")
	var fallback_loader := Loader.new()
	var refused: Array[StringName] = []
	fallback_loader.world_refused.connect(func(id: StringName, _missing: PackedStringArray) -> void: refused.append(id))
	fallback_loader.initial_world = &"synth_a"
	tree.root.add_child(fallback_loader)
	check(fallback_loader.current_world_id == &"synth_a", "missing saved world falls back to initial world")
	check(refused.is_empty(), "startup fallback does not emit refusal error")
	fallback_loader.free()

	# Fall back when saved world is non-playable (e.g. testbench).
	session.comfort.set_world("testbench")
	var nonplayable_loader := Loader.new()
	nonplayable_loader.initial_world = &"synth_a"
	tree.root.add_child(nonplayable_loader)
	check(nonplayable_loader.current_world_id == &"synth_a", "non-playable saved world falls back to initial world")
	nonplayable_loader.free()

	session.comfort = saved_comfort
	session.reduced_motion = saved_reduced
	if FileAccess.file_exists(cfg_path):
		DirAccess.remove_absolute(cfg_path)


func _signal_counts(session: SessionState, card: GraphicsCard, host: Viewport) -> Dictionary:
	return {
		"focus_changed": session.focus_changed.get_connections().size(),
		"input_focus_changed": session.input_focus_changed.get_connections().size(),
		"comfort_changed": session.comfort.changed.get_connections().size(),
		"graphics_applied": session.graphics.applied.get_connections().size(),
		"link_received": session.link.received.get_connections().size(),
		"link_state": session.link.state_changed.get_connections().size(),
		"mirror_changed": session.mirror.changed.get_connections().size(),
		"card_visibility": card.visibility_changed.get_connections().size(),
		"terminal_view_painted": session.terminal_view.painted.get_connections().size(),
		"viewport_resized": host.size_changed.get_connections().size(),
	}


func _check_world_freed(tree: SceneTree, world: Node3D, label: String) -> void:
	# process_frame fires before the deletion queue is flushed. Allow a full frame to finish.
	for _frame in range(2):
		if not is_instance_valid(world):
			break
		await tree.process_frame
	check(not is_instance_valid(world), "%s freed after switch" % label)


func test_live_switch_roundtrip_updates_settings_occlusion_binder_and_leaks_nothing() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := tree.root.get_node("Session") as SessionState
	var saved_comfort := session.comfort
	var saved_reduced := session.reduced_motion
	var cfg_path := "user://switch-roundtrip-%d.cfg" % Time.get_ticks_usec()
	session.comfort = Comfort.new(cfg_path)
	session.comfort.set_world("synth_a")
	session.reduced_motion = true

	var scene_a := _pack_world(SynthWorldA.new(), "res://worlds/synth_a/synth_a.tscn")
	var scene_b := _pack_world(SynthWorldB.new(), "res://worlds/synth_b/synth_b.tscn")
	check(scene_a != null and scene_b != null, "packed synthetic worlds for roundtrip")

	var host := SubViewport.new()
	host.size = Vector2i(1280, 720)
	tree.root.add_child(host)

	var loader := Loader.new()
	loader.name = "WorldLoader"
	loader.initial_world = &"synth_a"
	host.add_child(loader)

	var card := GraphicsCard.new()
	card.name = "Graphics"
	card.discover_worlds = func() -> Array[Dictionary]:
		return [
			{"id": &"synth_a", "name": "Synth Alpha"},
			{"id": &"synth_b", "name": "Synth Beta"},
		]
	card.visible = false
	host.add_child(card)

	var mount_desktop := func(room: Node3D) -> void:
		var profile := WorldContract.profile_of(room)
		card.set_world_name(profile.display_name)
		if WorldContract.is_playable(room):
			var desktop := Desktop.new()
			room.add_child(desktop)
			desktop.setup(room, loader.user, card, loader.binder)
	loader.world_ready.connect(mount_desktop)
	mount_desktop.call(loader.world)

	var world_picker := card.find_child("WorldPicker", true, false) as OptionButton
	check(world_picker != null and world_picker.item_count == 2 and world_picker.allow_reselect,
		"WorldPicker lists both discovered worlds and allows reselect")
	check(world_picker.selected == 0, "WorldPicker selects initial world")
	check(card._title.text == "Synth Alpha   /   Settings", "Settings title shows initial world")
	check(Occlusion.between(Vector3(-2.0, 1.0, 2.0), Vector3(2.0, 1.0, 2.0)) == Occlusion.Barrier.SOLID,
		"World A configures X-axis occlusion wall")
	check(Occlusion.between(Vector3(3.0, 1.0, -2.0), Vector3(3.0, 1.0, 2.0)) == Occlusion.Barrier.CLEAR,
		"World A leaves Z-axis ray clear")
	var binder_a := loader.binder
	var world_a := loader.world
	check(session.desk_for_agent == binder_a.desk_for_agent, "Session desk_for_agent bound to World A")
	var baseline := _signal_counts(session, card, host)

	# Switch A -> B via Settings World dropdown.
	card.show()
	world_picker.select(1)
	world_picker.item_selected.emit(1)
	check(not card.visible, "selecting a different world closes Settings")
	check(session.comfort.world == "synth_b" and Comfort.new(cfg_path).world == "synth_b",
		"selected world persisted to comfort settings")
	check(loader.current_world_id == &"synth_b", "loader switched to World B")
	check(not world_a.is_inside_tree(), "World A removed from tree")
	check(card._title.text == "Synth Beta   /   Settings", "Settings title updated to World B")
	check(Occlusion.between(Vector3(-2.0, 1.0, 2.0), Vector3(2.0, 1.0, 2.0)) == Occlusion.Barrier.CLEAR,
		"World B clears World A occlusion wall")
	check(Occlusion.between(Vector3(3.0, 1.0, -2.0), Vector3(3.0, 1.0, 2.0)) == Occlusion.Barrier.SOLID,
		"World B configures Z-axis occlusion wall")
	check(session.desk_for_agent == loader.binder.desk_for_agent and loader.binder != binder_a,
		"Session desk_for_agent rebound to World B DeskBinder")
	check(loader.user.global_position.is_equal_approx(Vector3(-2.0, 0.0, 3.0) + Vector3(0, 0, 1.42)),
		"user relocated to World B arrival")
	await _check_world_freed(tree, world_a, "World A")
	var counts_b := _signal_counts(session, card, host)
	check(counts_b == baseline, "zero signal leaks after A -> B: %s vs %s" % [counts_b, baseline])

	# Switch B -> A via Settings World dropdown.
	card.show()
	check(world_picker.selected == 1, "reopening Settings keeps World B selected")
	var world_b := loader.world
	world_picker.select(0)
	world_picker.item_selected.emit(0)
	check(not card.visible, "switching back closes Settings")
	check(session.comfort.world == "synth_a" and Comfort.new(cfg_path).world == "synth_a",
		"switch back persisted to comfort settings")
	check(loader.current_world_id == &"synth_a", "loader switched back to World A")
	check(card._title.text == "Synth Alpha   /   Settings", "Settings title restored to World A")
	check(Occlusion.between(Vector3(-2.0, 1.0, 2.0), Vector3(2.0, 1.0, 2.0)) == Occlusion.Barrier.SOLID,
		"World A occlusion wall restored after roundtrip")
	check(loader.user.global_position.is_equal_approx(Vector3(1.0, 0.0, 4.0) + Vector3(0, 0, 1.42)),
		"user relocated back to World A arrival")
	await _check_world_freed(tree, world_b, "World B")
	var counts_a2 := _signal_counts(session, card, host)
	check(counts_a2 == baseline, "zero signal leaks after A -> B -> A: %s vs %s" % [counts_a2, baseline])

	# Refused world selection keeps Settings open, does not persist invalid id, and reverts dropdown.
	var broken_scene := PackedScene.new()
	var broken_root := Node3D.new()
	broken_scene.pack(broken_root)
	broken_root.free()
	broken_scene.take_over_path("res://worlds/broken_switch/broken_switch.tscn")
	card.discover_worlds = func() -> Array[Dictionary]:
		return [
			{"id": &"synth_a", "name": "Synth Alpha"},
			{"id": &"broken_switch", "name": "Broken Switch"},
		]
	card._refresh_worlds()
	card.show()
	var refused_ids: Array[StringName] = []
	loader.world_refused.connect(func(id: StringName, _missing: PackedStringArray) -> void: refused_ids.append(id))
	world_picker.select(1)
	world_picker.item_selected.emit(1)
	check(refused_ids == [&"broken_switch"], "invalid world emits world_refused")
	check(card.visible, "refused switch keeps Settings open")
	check(loader.current_world_id == &"synth_a", "refused switch keeps current world active")
	check(session.comfort.world == "synth_a", "refused switch does not overwrite saved world")
	check(world_picker.selected == 0, "refused switch reverts dropdown selection")
	card.hide()

	# Free host and confirm Occlusion and Session callables tear down cleanly.
	host.free()
	check(Occlusion.between(Vector3(-2.0, 1.0, 0.0), Vector3(2.0, 1.0, 0.0)) == Occlusion.Barrier.CLEAR,
		"Occlusion cleared after world teardown")
	check(not session.desk_for_agent.is_valid() and not session.desk_in_range.is_valid(),
		"Session desk callables cleared on DeskBinder teardown")

	session.comfort = saved_comfort
	session.reduced_motion = saved_reduced
	if FileAccess.file_exists(cfg_path):
		DirAccess.remove_absolute(cfg_path)
