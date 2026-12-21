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
	var desk := preload("res://worlds/meridian/desk/hero_desk.tscn").instantiate() as Node3D
	desk.rotate_y(.8)
	root.add_child(desk)
	desk.get_node("seat_mascot").add_child(actor)
	var screen := desk.get_node("monitor_surface") as Node3D
	var heads: Array[Mesh] = []
	for id: StringName in [&"bot", &"pi", &"crab", &"penguin", &"arch", &"herald"]:
		actor.set_species(id)
		actor.set_mood(&"content")
		var head: MeshInstance3D = actor.get_node("Head")
		assert(head.mesh not in heads and head.position.y == 0.5, str(id))
		assert(head.mesh == Cast.Sculpt.new().build(id).Head, str(id))
		heads.append(head.mesh)
		var bounds := AABB()
		for part: MeshInstance3D in actor.find_children("*", "MeshInstance3D", true, false):
			var local := actor.global_transform.affine_inverse() * part.global_transform
			bounds = bounds.merge(local * part.get_aabb())
		assert(bounds.size.x >= 0.49 and bounds.size.x <= 0.56, str(bounds))
		assert(bounds.position.y > -0.001 and bounds.end.y > 0.64, str(bounds))
		var eyes := head.get_node("Eyes") as Node3D
		var open := eyes.scale.y
		for mood: StringName in [&"content", &"angry", &"happy", &"stab"]:
			actor.set_mood(mood)
			actor.set_speaking(0.8)
			actor.set_attention(Vector3(0.8, 0.5, 1.0))
			assert(not actor.is_processing())
			if mood == &"stab":
				var focus := head.transform
				assert(head.rotation.x > .1 and head.rotation.y < -.35 and eyes.position.y < 0, str(id))
				assert(eyes.scale.y > .45 and eyes.scale.y < open, str(id))
				var jaw := head.get_node("Jaw") as Node3D
				assert(jaw.visible and (jaw.rotation.x > 0 if id == &"penguin" else jaw.scale.y > .7))
				actor.set_speaking(.7, -.7)
				var rounded := jaw.scale
				var angle := jaw.rotation.x
				actor.set_speaking(.7, .7)
				assert(jaw.scale.x > rounded.x, str(id, " widens for front vowels"))
				if id == &"penguin":
					assert(jaw.rotation.x < angle and jaw.rotation.x > 0)
				else:
					assert(jaw.scale.y < rounded.y)
				actor.set_speaking(.06)
				assert(jaw.rotation.x < .06 if id == &"penguin" else jaw.scale.y < .25)
				actor.set_attention(Vector3(-1, 1, -.5))
				assert(head.transform.is_equal_approx(focus), str(id))
			else:
				assert(head.rotation.y > 0)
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
		# Cross the seat while the actor taps, speaks, then pauses to read.
		for i in 120:
			actor.set_typing(1 if i < 80 else 0)
			actor.set_speaking(.8 if i >= 40 else 0.0)
			actor.set_attention(Vector3(sin(i * .08), .9, .5))
			actor._process(1.0 / 60)
			if i >= 30:
				var view := screen.global_transform.affine_inverse() * head.global_transform
				var hit := view.origin - view.basis.z * (view.origin.z / view.basis.z.z)
				assert(absf(hit.x) < .3 and absf(hit.y) < .17, str(id, hit))
				assert(eyes.position.x < 0 and eyes.position.y < 0 and eyes.scale.y < open, str(id))
		actor.set_reduced_motion(true)
		actor.set_speaking(0)
		actor.set_attention(Vector3(0, .5, 1))
	print("Cast smoke passed")
	quit(0)
