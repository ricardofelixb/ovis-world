extends "res://tests/case.gd"

const WorldContract = preload("res://core/world_contract.gd")
const WorldProfile = preload("res://worlds/shared/world_profile.gd")
const FloorPlan = preload("res://worlds/shared/floor_plan.gd")
const DeskBinder = preload("res://core/presentation/desk_binder.gd")
const Walk = preload("res://core/interaction/walk.gd")
const Occlusion = preload("res://core/audio/occlusion.gd")
const AudioDirector = preload("res://core/audio/audio_director.gd")
const OfficeOverview = preload("res://core/interaction/office_overview.gd")
const SessionState = preload("res://core/session.gd")
const Weather = preload("res://worlds/shared/weather.gd")
const TimeOfDay = preload("res://worlds/shared/time_of_day.gd")


class SyntheticFloor extends FloorPlan:
	const WALLS: Array[Rect2] = [Rect2(-0.5, -4.0, 1.0, 6.0)]

	func _init() -> void:
		build_navmesh(Vector2(-8.0, 8.0), Vector2(-6.0, 6.0), [], WALLS, [Vector3(4.0, 0.0, -2.0)], [])

	func room_at(point: Vector3) -> int:
		return 0 if point.x >= 0.0 else 1

	func opaque_partitions() -> Array[Rect2]:
		return WALLS


class SyntheticWorld extends Node3D:
	var _profile: WorldProfile
	var last_hour := -1.0
	var last_weather := &""

	func _init() -> void:
		for anchor_name: String in ["arrival", "board", "rack", "desk_slot_01", "sound_zone_main"]:
			var marker := Marker3D.new()
			marker.name = anchor_name
			add_child(marker)
		(get_node("desk_slot_01") as Node3D).position = Vector3(4.0, 0.0, -2.0)
		(get_node("board") as Node3D).position = Vector3(0.0, 1.5, -3.0)
		(get_node("rack") as Node3D).position = Vector3(-3.0, 0.0, 3.0)
		var shot := Camera3D.new()
		shot.name = "shot_arrival"
		add_child(shot)

	func set_time_weather(hour: float, weather: StringName) -> void:
		last_hour = hour
		last_weather = weather

	func world_profile() -> WorldProfile:
		if _profile:
			return _profile
		_profile = WorldProfile.new()
		_profile.id = &"synthetic"
		_profile.display_name = "Synthetic"
		_profile.playable = true
		_profile.floor_plan = SyntheticFloor.new()
		_profile.room_names = PackedStringArray(["Hall", "Annex"])
		_profile.sound_zones = [
			{"anchor": "sound_zone_main", "size": Vector3(8, 4, 8), "send": 0.2},
		]
		return _profile


static func _collect_scripts(dir_path: String, out: PackedStringArray) -> void:
	var dir := DirAccess.open(dir_path)
	if not dir:
		return
	for file: String in dir.get_files():
		if file.ends_with(".gd"):
			out.append(dir_path.path_join(file))
	for sub: String in dir.get_directories():
		_collect_scripts(dir_path.path_join(sub), out)


func test_core_systems_do_not_reference_meridian() -> void:
	var scripts := PackedStringArray([
		"res://main.gd",
		"res://core/world_contract.gd",
		"res://core/world_loader.gd",
	])
	for dir_path: String in [
		"res://core/audio",
		"res://core/interaction",
		"res://core/presentation",
		"res://core/voice",
		"res://core/settings",
	]:
		_collect_scripts(dir_path, scripts)
	check(scripts.size() > 20, "collected core gameplay scripts (%d)" % scripts.size())
	var offenders := PackedStringArray()
	for path: String in scripts:
		var source := FileAccess.get_file_as_string(path)
		if "res://worlds/meridian" in source:
			offenders.append(path)
	check(offenders.is_empty(), "core scripts must not reference res://worlds/meridian: %s" % [offenders])


func test_synthetic_playable_world_mounts_core_systems_without_meridian() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := SessionState.new()
	var world := SyntheticWorld.new()
	tree.root.add_child(session)
	tree.root.add_child(world)

	var missing := WorldContract.validate(world)
	check(missing.is_empty(), "synthetic world satisfies WorldContract: %s" % [missing])
	var profile := WorldContract.profile_of(world)
	check(WorldContract.is_playable(world), "synthetic world reports playable")
	check(profile.id == &"synthetic" and profile.display_name == "Synthetic", "profile metadata preserved")

	var binder := DeskBinder.new()
	world.add_child(binder)
	binder.mount(session, world, "")
	check(binder.stations.size() == 1, "DeskBinder binds synthetic desk slot")
	check(binder.board.is_inside_tree() and binder.rack.is_inside_tree(), "DeskBinder mounts board and rack")

	var user := Node3D.new()
	var eye := Camera3D.new()
	user.add_child(eye)
	world.add_child(user)
	var walk := Walk.new()
	world.add_child(walk)
	walk.setup(user, eye, profile.floor_plan)
	check(walk.floor_plan == profile.floor_plan, "Walk uses world floor plan")
	check(walk.floor_plan.surface(Vector3.ZERO) == "oak", "FloorPlan provides default surface")

	Occlusion.configure(profile.floor_plan)
	check(Occlusion.between(Vector3(-2.0, 1.0, 0.0), Vector3(2.0, 1.0, 0.0)) == Occlusion.Barrier.SOLID,
		"Occlusion uses world opaque partitions")
	check(Occlusion.between(Vector3(2.0, 1.0, 0.0), Vector3(4.0, 1.0, 0.0)) == Occlusion.Barrier.CLEAR,
		"Occlusion clears unobstructed rays")
	check(Occlusion.room_at(Vector3(2.0, 0.0, 0.0)) == 0 and Occlusion.room_at(Vector3(-2.0, 0.0, 0.0)) == 1,
		"Occlusion delegates room_at to FloorPlan")
	var acoustics := Occlusion.room_acoustics(Vector3.ZERO)
	var wet_scale: float = acoustics.get("wet_scale", 0.0)
	check(is_equal_approx(wet_scale, 1.0), "Occlusion provides default room acoustics")

	var audio := AudioDirector.new()
	world.add_child(audio)
	audio.mount(world, Weather.new(7), TimeOfDay.new())
	check(is_equal_approx(audio.zone_send_at(Vector3.ZERO), 0.2), "AudioDirector mounts profile sound zones")
	audio._process(0.05)

	var overview := OfficeOverview.new()
	world.add_child(overview)
	overview.open(binder, eye)
	check(overview.visible, "OfficeOverview opens on a non-Meridian world without cutaway")
	overview.advance(0.6)
	check(overview.desks.visible and overview.desks._headers.size() == 1,
		"OverviewDesks places partial rooms without out-of-bounds access")
	overview.close()
	check(not overview.visible, "OfficeOverview closes cleanly")

	var other_plan := FloorPlan.new()
	Occlusion.clear(other_plan)
	check(Occlusion.between(Vector3(-2.0, 1.0, 0.0), Vector3(2.0, 1.0, 0.0)) == Occlusion.Barrier.SOLID,
		"Occlusion.clear ignores non-active floor plans")
	Occlusion.clear(profile.floor_plan)
	check(Occlusion.between(Vector3(-2.0, 1.0, 0.0), Vector3(2.0, 1.0, 0.0)) == Occlusion.Barrier.CLEAR,
		"Occlusion.clear resets when active floor plan tears down")
	world.free()
	session.free()
