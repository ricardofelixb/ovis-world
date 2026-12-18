extends "res://tests/case.gd"

const Sheep = preload("res://characters/sheep/sheep_brain.gd")
var hands: Array[Transform3D] = []
var eye: Vector3
var head: Vector3


func _snapshot(rig: Skeleton3D) -> void:
	hands.clear()
	for side: String in ["L", "R"]:
		hands.append(rig.global_transform * rig.get_bone_global_pose(rig.find_bone("DEF-hand." + side)))
	eye = rig.get_bone_global_pose(rig.find_bone("DEF-eye.L")).basis.z
	head = rig.get_bone_global_pose(rig.find_bone("DEF-head")).basis.z


func _step(sheep: Sheep, rig: Skeleton3D) -> void:
	sheep.advance(0.01)
	rig.advance(0.01)
	rig.notification(Skeleton3D.NOTIFICATION_UPDATE_SKELETON)


func test_solved_landmarks_and_gaze_on_a_rotated_desk() -> void:
	var desk := preload("res://worlds/meridian/desk/hero_desk.tscn").instantiate() as Node3D
	desk.rotate_y(0.65)
	desk.position = Vector3(7, 1, -3)
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	var sheep := preload("res://characters/sheep/animated_sheep.tscn").instantiate() as Sheep
	desk.get_node("seat_mascot").add_child(sheep)
	var rig := sheep.get_node("Rig/SheepRig/Skeleton3D") as Skeleton3D
	rig.skeleton_updated.connect(_snapshot.bind(rig))
	var keys := desk.get_node("keyboard/home") as Node3D
	var handle := desk.get_node("mug/handle") as Node3D
	var resting := handle.global_position
	sheep.input.state = &"working"
	sheep.input.intensity = 1
	var worst := 0.0
	var wrist_min := INF
	var wrist_max := -INF
	var start := Time.get_ticks_usec()
	for i in 240:
		_step(sheep, rig)
		wrist_min = minf(wrist_min, hands[0].origin.y)
		wrist_max = maxf(wrist_max, hands[0].origin.y)
		for j in 2:
			var side := 1 - 2 * j
			var sole := hands[j] * Vector3(-side * 0.0395, -0.0526, 0.0594)
			var key := keys.to_global(Vector3(side * 0.09, 0, 0))
			worst = maxf(worst, sole.distance_to(key))
	print("Full update incl. modifier flush and samples: ", (Time.get_ticks_usec() - start) / 240.0, " us")
	print("Key contact max: ", worst, " m; wrist travel: ", wrist_max - wrist_min, " m")
	check(worst < 0.005, "Both sole contacts on home keys, max metres: %f" % worst)
	check(wrist_max - wrist_min >= .017, "visible wrist travel above planted toes: %f m" % (wrist_max - wrist_min))
	# Passing the desk or hearing a reply must not interrupt work between taps.
	var screen := desk.get_node("monitor_surface") as Node3D
	for phase in 3:
		sheep.input.intensity = 0 if phase == 2 else 1
		sheep.input.speaking_envelope = 0.7 if phase == 1 else 0.0
		sheep.input.user_distance = 5 if phase == 1 else 1
		var focused := true
		for i in 60:
			sheep.input.user_position = sheep.to_global(Vector3(0.9 - i * .03, 1, sheep.input.user_distance))
			_step(sheep, rig)
			var aim := screen.to_local(sheep.gaze.eyes.global_position)
			focused = focused and absf(aim.x) < .3 and absf(aim.y) < .17 and absf(aim.z) < .01
			focused = focused and eye.x < -.25 and head.x < -.15
		check(focused, "Eyes and head stay on this desk during work phase %d" % phase)
	sheep.input.state = &"blocked"
	sheep.input.user_distance = 2
	sheep.input.user_position = sheep.to_global(Vector3(0, 0.55, 2))
	for i in 200:
		_step(sheep, rig)
	var forward := head
	var looking := eye
	sheep.input.user_position = sheep.to_global(Vector3(1, 0.55, 2))
	var eyes_at := -1
	var head_at := -1
	for i in 30:
		_step(sheep, rig)
		if eyes_at == -1 and eye.distance_to(looking) > 0.03:
			eyes_at = i
		if head_at == -1 and head.distance_to(forward) > 0.03:
			head_at = i
	check(eye.x > 0.15 and head.x > 0.1, "Turn to the nearby player when blocked")
	print("Gaze lead: ", (head_at - eyes_at) * 10, " ms")
	check(eyes_at >= 0 and absi(head_at - eyes_at - 12) <= 2, "Eye/head onset: %d/%d" % [eyes_at, head_at])
	sheep.input.state = &"idle"
	worst = 0
	var lift := 0.0
	for i in 410:
		_step(sheep, rig)
		if i >= 150 and i < 360:
			var grip := hands[0] * Vector3(-0.03, -0.018, 0.088)
			worst = maxf(worst, grip.distance_to(handle.global_position))
			lift = maxf(lift, handle.global_position.y - resting.y)
	print("Grip contact max: ", worst, " m; lift: ", lift, " m")
	check(lift > 0.15 and worst < 0.005, "Moving mug contact: lift %f, error %f" % [lift, worst])
	check(handle.global_position.is_equal_approx(resting), "Return the mug to its coaster")
	keys.position.z += 2
	sheep.input.state = &"working"
	for i in 30:
		_step(sheep, rig)
	var authored := rig.global_transform * rig.get_bone_global_pose(rig.find_bone("DEF-hand.L"))
	check(hands[0].origin.distance_to(authored.origin) < 0.001, "Fall back when unreachable")
	desk.free()


func test_flag_belongs_to_blocked_and_a_departed_guest_gets_no_late_wave() -> void:
	var desk := preload("res://worlds/meridian/desk/hero_desk.tscn").instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	var sheep := preload("res://characters/sheep/animated_sheep.tscn").instantiate() as Sheep
	desk.get_node("seat_mascot").add_child(sheep)
	var flag := desk.get_node("flag") as Node3D
	var down := flag.rotation.z
	sheep.input.state = &"blocked"
	sheep.input.user_distance = 3
	sheep.advance(0.1)
	sheep.input.user_distance = 7
	for i in 16:
		sheep.advance(0.1)
	check(is_zero_approx(flag.rotation.z), "Blocked raises the real pennant")
	check(sheep.playback.get_current_node() == &"patient", "Cancel the queued wave on departure")
	sheep.input.state = &"idle"
	sheep.advance(0.25)
	check(is_equal_approx(flag.rotation.z, down), "Clear the pennant")
	desk.free()
