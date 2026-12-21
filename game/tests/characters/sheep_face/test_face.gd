extends "res://tests/case.gd"

const SessionState = preload("res://core/session.gd")
const Sheep = preload("res://characters/sheep/sheep_brain.gd")


func test_roaming_speech_blends_on_the_working_face_and_resets_immediately() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var session := root.get_node("Session") as SessionState
	var previous := session.reduced_motion
	var eye := Camera3D.new()
	root.add_child(eye)
	var sheep := preload("res://characters/sheep/animated_sheep.tscn").instantiate() as Sheep
	eye.add_child(sheep)
	var face := sheep.gaze.face
	var lips := ["jawOpen", "viseme_A", "viseme_E", "viseme_O", "viseme_U", "mouthPucker", "mouthFunnel"]
	var stress := ["browInnerUp", "cheekSquintLeft", "cheekSquintRight"]
	for side: String in ["Left", "Right"]:
		for shape: String in ["mouthStretch", "mouthLowerDown", "mouthUpperUp"]:
			lips.append(shape + side)
	for reduced: bool in [false, true]:
		session.reduced_motion = reduced
		sheep.input.state = &"working"
		sheep.advance(.01)
		var speaker := preload("res://core/voice/speaker.gd").new()
		eye.add_child(speaker)
		speaker.mount()
		speaker.roaming_source = weakref(sheep)
		speaker.sentence({"sentence_id":1, "text":"Test.", "final":false})
		var pcm := PackedByteArray()
		pcm.resize(480 * 2)
		for i in 480:
			var t := TAU * i / 24000
			pcm.encode_s16(2 * i, roundi(4800 * (sin(300*t) + sin(750*t) + sin(1800*t) + sin(4500*t))))
		speaker.queue[0].data = pcm
		speaker.sentence({"sentence_id":1, "text":"Test.", "final":true})
		speaker._process(.06)
		sheep.advance(.01)
		for key: String in lips:
			check(face.get_blend_shape_value(face.find_blend_shape_by_name(key)) > .01, key + " blends")
		for key: String in stress:
			var amount := face.get_blend_shape_value(face.find_blend_shape_by_name(key))
			check(amount == 0 if reduced else amount > 0 and amount < .25, key + " follows motion preference")
		check(face.get_blend_shape_value(face.find_blend_shape_by_name("eyeSquintLeft")) > .15, "still reading")
		speaker.interrupt()
		for key: String in lips + stress:
			check(face.get_blend_shape_value(face.find_blend_shape_by_name(key)) == 0, key + " resets on interrupt")
		check(face.get_blend_shape_value(face.find_blend_shape_by_name("mouthPressLeft")) > .2, "restore focus")
		speaker.free()
	session.reduced_motion = previous
	eye.free()


func test_closure_press_coexists_with_the_speech_blink() -> void:
	var sheep := preload("res://characters/sheep/animated_sheep.tscn").instantiate() as Sheep
	(Engine.get_main_loop() as SceneTree).root.add_child(sheep)
	sheep.input.state = &"idle"
	sheep.advance(.01)
	var face := sheep.gaze.face
	sheep.input.speaking_envelope = .1
	sheep.gaze.set_speaking(.1, Vector4.ZERO, .8, false)
	sheep.advance(.01)
	for key: String in ["mouthClose", "mouthPressLeft", "mouthPressRight"]:
		check(face.get_blend_shape_value(face.find_blend_shape_by_name(key)) > .1, key + " holds through advance")
	sheep.input.state = &"offline"
	sheep.advance(.01)
	for key: String in ["mouthClose", "mouthPressLeft", "mouthPressRight", "jawOpen"]:
		check(face.get_blend_shape_value(face.find_blend_shape_by_name(key)) == 0, key + " rests offline")
	sheep.free()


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
