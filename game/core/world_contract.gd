extends RefCounted

const WorldProfile = preload("res://worlds/shared/world_profile.gd")
const REQUIRED := ["arrival", "board", "rack", "desk_slot_*", "sound_zone_*", "shot_*"]
const DEFAULT_WORLD := &"meridian"

static var _discovered_cache: Array[Dictionary] = []
static var _discovered_cached := false


static func validate(world: Node3D) -> PackedStringArray:
	var missing := PackedStringArray()
	for anchor: String in REQUIRED:
		if not find_anchor(world, anchor):
			missing.append(anchor)
	if not world.has_method(&"set_time_weather") or world.get_method_argument_count(&"set_time_weather") != 2:
		missing.append("set_time_weather")
	return missing


static func find_anchor(world: Node3D, pattern: String) -> Node3D:
	var type := "Camera3D" if pattern == "shot_*" else "Node3D"
	# Require a nonempty suffix, including on anchors nested in subscenes.
	var matches := world.find_children(pattern.replace("*", "?*"), type, true, false)
	return null if matches.is_empty() else matches[0] as Node3D


static func profile_of(world: Node3D) -> WorldProfile:
	if world and world.has_method(&"world_profile"):
		var profile: Variant = world.call(&"world_profile")
		if profile is WorldProfile:
			return profile
	return WorldProfile.new()


static func is_playable(world: Node3D) -> bool:
	return world != null and profile_of(world).playable


static func clear_discovery_cache() -> void:
	_discovered_cache.clear()
	_discovered_cached = false


static func discover_worlds(worlds_dir := "res://worlds", refresh := false) -> Array[Dictionary]:
	var use_cache := worlds_dir == "res://worlds"
	if use_cache and _discovered_cached and not refresh:
		return _copy_worlds(_discovered_cache)
	var found: Array[Dictionary] = []
	var dir := DirAccess.open(worlds_dir)
	if dir:
		for id: String in dir.get_directories():
			if not id.is_valid_ascii_identifier():
				continue
			var path := "%s/%s/%s.tscn" % [worlds_dir, id, id]
			if not ResourceLoader.exists(path):
				continue
			var scene := ResourceLoader.load(path, "PackedScene") as PackedScene
			if not scene:
				continue
			var candidate := scene.instantiate()
			var world := candidate as Node3D
			if world and validate(world).is_empty() and is_playable(world):
				var profile := profile_of(world)
				var title := profile.display_name if not profile.display_name.is_empty() else id.capitalize()
				found.append({"id": StringName(id), "name": title})
			if candidate:
				candidate.free()
	found.sort_custom(_compare_worlds)
	if use_cache:
		_discovered_cache = found
		_discovered_cached = true
	return _copy_worlds(found)


static func _copy_worlds(worlds: Array[Dictionary]) -> Array[Dictionary]:
	var copy: Array[Dictionary] = []
	for entry: Dictionary in worlds:
		copy.append(entry.duplicate())
	return copy


static func _compare_worlds(a: Dictionary, b: Dictionary) -> bool:
	var id_a := str(a.get("id", ""))
	var id_b := str(b.get("id", ""))
	var default_id := String(DEFAULT_WORLD)
	if id_a == default_id and id_b != default_id:
		return true
	if id_b == default_id and id_a != default_id:
		return false
	var name_a := str(a.get("name", "")).to_lower()
	var name_b := str(b.get("name", "")).to_lower()
	return name_a < name_b if name_a != name_b else id_a < id_b
