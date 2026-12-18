extends RefCounted

const REQUIRED := ["arrival", "board", "rack", "desk_slot_*", "sound_zone_*", "shot_*"]


static func validate(world: Node3D) -> PackedStringArray:
	var missing := PackedStringArray()
	for anchor: String in REQUIRED:
		var type := "Camera3D" if anchor == "shot_*" else "Node3D"
		# Require a nonempty suffix, including on anchors nested in subscenes.
		if world.find_children(anchor.replace("*", "?*"), type, true, false).is_empty():
			missing.append(anchor)
	if not world.has_method(&"set_time_weather") or world.get_method_argument_count(&"set_time_weather") != 2:
		missing.append("set_time_weather")
	return missing
