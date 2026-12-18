extends SceneTree

const Cast = preload("cast.gd")

# Run in a debug build. Default to failure even if an assertion aborts the test.
func _initialize() -> void:
	_check.call_deferred()

func _check() -> void:
	create_timer(5.0).timeout.connect(quit.bind(1))
	var scene := load("res://characters/cast/cast.tscn") as PackedScene
	assert(scene != null)
	var actor := scene.instantiate() as Cast
	assert(actor != null)
	actor.set_reduced_motion(true)
	root.add_child(actor)
	var heads: Array[Mesh] = []
	for id: StringName in [&"bot", &"crab", &"penguin", &"arch", &"herald"]:
		actor.set_species(id)
		actor.set_mood(&"content")
		var head: MeshInstance3D = actor.get_node("Head")
		assert(head.mesh not in heads and head.position.y == 0.5)
		heads.append(head.mesh)
		var bounds := AABB()
		for part: MeshInstance3D in actor.find_children("*", "MeshInstance3D", true, false):
			bounds = bounds.merge(part.global_transform * part.get_aabb())
		assert(bounds.size.x >= 0.49 and bounds.size.x <= 0.56, str(bounds))
		assert(bounds.position.y > -0.001 and bounds.end.y > 0.64, str(bounds))
		for mood: StringName in [&"angry", &"happy", &"stab"]:
			actor.set_mood(mood)
			actor.set_speaking(0.8)
			actor.set_attention(Vector3(0.8, 0.5, 1.0))
			assert(head.rotation.y > 0 and not actor.is_processing())
			actor.set_attention(Vector3(0, 0.5, 1.0))
			actor.set_speaking(0)
		var hand: MeshInstance3D = actor.get_node("Hand1")
		var reach := hand.transform * hand.get_aabb()
		assert(reach.has_point(Vector3(hand.position.x, 0.121, 0.30)), str(reach))
		actor.set_mood(&"content")
		var resting_z := hand.position.z
		actor.set_reduced_motion(false)
		assert(actor.is_processing())
		actor.set_mood(&"stab")
		# process_frame fires before nodes update. Wait for a full animated frame.
		await process_frame
		await process_frame
		assert(hand.position.z > resting_z)
		actor.set_reduced_motion(true)
	actor.set_species(&"bot")
	var reused_head: MeshInstance3D = actor.get_node("Head")
	assert(reused_head.mesh == heads[0])
	print("Cast smoke passed")
	quit(0)
