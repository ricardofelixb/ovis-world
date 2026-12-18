extends SceneTree


func _initialize() -> void:
	var source := ProjectSettings.globalize_path("res://../assets/characters/sheep/motions.glb")
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	if document.append_from_file(source, state) != OK:
		quit(1)
		return
	var scene := document.generate_scene(state)
	var library := (scene.get_node("AnimationPlayer") as AnimationPlayer).get_animation_library("")
	for key in library.get_animation_list():
		var clip := library.get_animation(key)
		if key in [&"sit", &"thinking", &"patient", &"speak", &"type_slow", &"type_medium", &"type_fast"]:
			clip.loop_mode = Animation.LOOP_LINEAR
		for i in clip.get_track_count():
			clip.track_set_path(i, NodePath("Rig/" + str(clip.track_get_path(i))))
	var result := ResourceSaver.save(library, "res://characters/sheep/motions.res", ResourceSaver.FLAG_COMPRESS)
	scene.free()
	quit(result)
