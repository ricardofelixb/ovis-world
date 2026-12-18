extends "res://tests/case.gd"


func test_actions_animate_the_seated_rig() -> void:
	const PATH := "res://characters/sheep/motions.res"
	check(ResourceLoader.exists(PATH), "Missing packed Blender actions")
	if not ResourceLoader.exists(PATH):
		return
	var library := load(PATH) as AnimationLibrary
	var sheep := (load("res://characters/sheep/sheep.tscn") as PackedScene).instantiate()
	for action: String in ["sit", "type_slow", "type_medium", "type_fast", "thinking", "coffee",
			"stretch", "glance", "flag", "wave", "patient", "celebrate", "nod", "listen", "speak"]:
		var anim := library.get_animation(action)
		var moving := false
		for i in anim.get_track_count():
			var path := anim.track_get_path(i)
			var skeleton := sheep.get_node(path) as Skeleton3D
			check(skeleton.find_bone(path.get_subname(0)) >= 0, str(path))
			for key in anim.track_get_key_count(i):
				if anim.track_get_key_value(i, key) != anim.track_get_key_value(i, 0):
					moving = true
		check(moving, action + " should not be a static pose")
	sheep.free()
