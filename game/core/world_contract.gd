extends RefCounted

const WorldProfile = preload("res://worlds/shared/world_profile.gd")
const REQUIRED := ["arrival", "board", "rack", "desk_slot_*", "sound_zone_*", "shot_*"]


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
