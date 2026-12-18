extends "res://tests/case.gd"

const SessionState = preload("res://core/session.gd")
const Sheep = preload("res://characters/sheep/sheep_brain.gd")


func test_speech_rest_and_reduced_celebration() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var session := root.get_node("Session") as SessionState
	var previous := session.reduced_motion
	var peaks: Array[float] = []
	for reduced: bool in [false, true]:
		session.reduced_motion = reduced
		var sheep := preload("res://characters/sheep/animated_sheep.tscn").instantiate() as Sheep
		root.add_child(sheep)
		var rig := sheep.get_node("Rig/SheepRig/Skeleton3D") as Skeleton3D
		var face := rig.get_node("SK_Face") as MeshInstance3D
		var lids := face.find_blend_shape_by_name("eyeBlinkLeft")
		var jaw := face.find_blend_shape_by_name("jawOpen")
		sheep.input.state = &"idle"
		sheep.input.speaking_envelope = 0.7
		sheep.advance(0.1)
		check(face.get_blend_shape_value(jaw) > 0.4, "Use the speaking envelope")
		sheep.input.speaking_envelope = 0
		var blink := 0.0
		for i in 50:
			sheep.advance(0.01)
			blink = maxf(blink, face.get_blend_shape_value(lids))
		check(blink > 0.9, "Blink after speech")
		sheep.input.state = &"working"
		sheep.input.user_distance = 1
		sheep.input.user_position = sheep.to_global(Vector3(.7, 1, 1))
		sheep.input.speaking_envelope = .7
		var gaze := sheep.get_node("Gaze") as Marker3D
		var squint := face.find_blend_shape_by_name("eyeSquintLeft")
		var scan := 0.0
		var focus := 0.0
		for i in 150:
			sheep.advance(0.01)
			scan = maxf(scan, absf(gaze.position.x))
			focus = maxf(focus, face.get_blend_shape_value(squint))
		check(scan > 0.002 and scan < 0.04 and gaze.position.y < .5, "Read below eye level even without a desk")
		check(is_equal_approx(face.get_blend_shape_value(jaw), .7), "Keep speech during work")
		check(focus > .15 and focus < .6, "Attentive, not closed")
		sheep.input.speaking_envelope = 0
		sheep.input.state = &"idle"
		sheep.advance(.5)
		check(gaze.position.x > .6 and is_zero_approx(face.get_blend_shape_value(squint)), "Relax and track again")
		sheep.input.state = &"done-unseen"
		var flight := false
		var peak := 0.0
		var ear := rig.find_bone("DEF-ear.L.01")
		for i in 160:
			sheep.advance(0.01)
			var plane := sheep.get_node_or_null("Plane") as Node3D
			flight = flight or (plane and plane.visible)
			peak = maxf(peak, rig.get_bone_pose_rotation(ear).get_angle())
		peaks.append(peak)
		check(flight != reduced, "Paper plane only with motion enabled")
		sheep.input.state = &"offline"
		sheep.advance(1)
		check(face.get_blend_shape_value(lids) == 0 and face.get_blend_shape_value(jaw) == 0, "At rest")
		sheep.free()
	check(peaks[0] > 0.3 and peaks[1] < peaks[0] * 0.5, "Reduce physical amplitude: %s" % [peaks])
	session.reduced_motion = previous
