extends "res://tests/case.gd"

const SHEEP := "res://characters/sheep/animated_sheep.tscn"


func test_only_the_input_can_request_work_or_attention() -> void:
	check(ResourceLoader.exists(SHEEP), "Need a state-driven seated sheep")
	if not ResourceLoader.exists(SHEEP):
		return
	var sheep := (load(SHEEP) as PackedScene).instantiate()
	(Engine.get_main_loop() as SceneTree).root.add_child(sheep)
	var state: Resource = sheep.get("input")
	var player: AnimationNodeStateMachinePlayback = sheep.get_node("Tree").get("parameters/playback")
	state.set("intensity", 1)
	state.set("speaking_envelope", 1)
	for pair: Array in [["unknown", "still"], ["offline", "still"], ["invalid", "still"],
			["idle", "speak"], ["working", "typing"]]:
		state.set("state", pair[0])
		sheep.call("advance", 0.1)
		check(player.get_current_node() == str(pair[1]), str(pair))
	state.set("intensity", 0)
	sheep.call("advance", 0.1)
	check(player.get_current_node() == &"thinking", "No bytes, no typing")
	state.set("speaking_envelope", 0)
	for pair: Array in [["listening", "listen"], ["nod", "nod"], ["idle", "sit"],
			["done-unseen", "celebrate"], ["blocked", "flag"]]:
		state.set("state", pair[0])
		sheep.call("advance", 0.1)
		check(player.get_current_node() == str(pair[1]), str(pair))
		for i in 350:
			sheep.call("advance", 0.1)
			if i > 16 and pair[0] == "done-unseen":
				check(player.get_current_node() in [&"coffee", &"sit"], "Don't celebrate twice")
			if i > 8 and pair[0] == "blocked":
				check(player.get_current_node() == &"patient", "No wave across the room")
			if pair[0] == "idle":
				check(player.get_current_node() in [&"sit", &"coffee", &"stretch", &"glance"], "Idle variation")
	var waves := 0
	for sample: Array in [[4, 20], [4.1, 1], [3, 20], [6.1, 1], [2, 610], [5, 1], [2, 20]]:
		state.set("user_distance", sample[0])
		var frames: int = sample[1]
		for i in frames:
			var prior := player.get_current_node()
			sheep.call("advance", 0.1)
			if prior != &"wave" and player.get_current_node() == &"wave":
				waves += 1
	check(waves == 3, "Wave only on entry after 6 m or 60 s, got %d" % waves)
	sheep.free()


func test_v_listening_pauses_typing_and_acknowledge_nods_before_resuming() -> void:
	const SessionState = preload("res://core/session.gd")
	var root := (Engine.get_main_loop() as SceneTree).root
	var session := root.get_node("Session") as SessionState
	var previous := session.reduced_motion
	session.reduced_motion = false
	var sheep := (load(SHEEP) as PackedScene).instantiate() as Node3D
	root.add_child(sheep)
	var state: Resource = sheep.get("input")
	var player: AnimationNodeStateMachinePlayback = sheep.get_node("Tree").get("parameters/playback")
	var face: MeshInstance3D = sheep.get_node("Rig/SheepRig/Skeleton3D/SK_Face")
	var gaze: Marker3D = sheep.get_node("Gaze")
	state.set("state", &"working")
	state.set("intensity", 1.0)
	state.set("user_distance", 4.0)
	state.set("user_position", sheep.to_global(Vector3(1.2, 1.0, 2.0)))
	sheep.call("advance", 0.2)
	check(player.get_current_node() == &"typing", "starts typing")
	sheep.call("set_listening", true)
	sheep.call("advance", 0.2)
	check(player.get_current_node() == &"listen", "pauses typing to listen while recording V")
	check(gaze.position.x > 0.6, "turns gaze onto distant speaker while listening")
	check(face.get_blend_shape_value(face.find_blend_shape_by_name("eyeWideLeft")) == 0.0, "calm relaxed eyes while listening")
	sheep.call("set_listening", false)
	sheep.call("acknowledge_send")
	sheep.call("advance", 0.1)
	check(player.get_current_node() == &"nod", "nods immediately on V send")
	for i in 30:
		sheep.call("advance", 0.1)
	check(player.get_current_node() == &"typing", "resumes typing after nod finishes")
	for fallback: StringName in [&"waiting", &"failed", &"unknown"]:
		state.set("state", fallback)
		sheep.call("set_listening", true)
		sheep.call("advance", 0.1)
		check(player.get_current_node() == &"listen", "listens while " + str(fallback))
		sheep.call("set_listening", false)
		sheep.call("acknowledge_send")
		sheep.call("advance", 0.1)
		check(player.get_current_node() == &"nod", "nods while " + str(fallback))
		for i in 30:
			sheep.call("advance", 0.1)
		check(player.get_current_node() == &"still", "returns to fallback after nod while " + str(fallback))
	state.set("state", &"working")
	session.reduced_motion = true
	sheep.call("acknowledge_send")
	sheep.call("advance", 0.1)
	check(player.get_current_node() == &"typing", "reduced motion skips nod")
	session.reduced_motion = previous
	sheep.free()


func test_preparing_bridges_nod_to_working_and_clears_on_cancel_or_expiry() -> void:
	const SessionState = preload("res://core/session.gd")
	var root := (Engine.get_main_loop() as SceneTree).root
	var session := root.get_node("Session") as SessionState
	var previous := session.reduced_motion
	session.reduced_motion = false
	var sheep := (load(SHEEP) as PackedScene).instantiate() as Node3D
	root.add_child(sheep)
	var state: Resource = sheep.get("input")
	var player: AnimationNodeStateMachinePlayback = sheep.get_node("Tree").get("parameters/playback")
	var gaze: Marker3D = sheep.get_node("Gaze")
	state.set("state", &"idle")
	state.set("user_distance", 2.0)
	state.set("user_position", sheep.to_global(Vector3(1.2, 1.0, 2.0)))
	sheep.call("advance", 0.2)
	check(player.get_current_node() == &"sit" and gaze.position.x > 0.6, "idle sheep looks at nearby user")
	sheep.call("set_listening", true)
	sheep.call("advance", 0.1)
	sheep.call("set_listening", false)
	sheep.call("acknowledge_send")
	sheep.call("set_preparing", 4.0)
	sheep.call("advance", 0.1)
	check(player.get_current_node() == &"nod", "nods before preparing")
	for i in 12:
		sheep.call("advance", 0.1)
	check(player.get_current_node() == &"thinking", "bridges nod to thinking while waiting for working")
	check(absf(gaze.position.x) < 0.25, "turns gaze back to monitor while preparing")
	state.set("state", &"working")
	state.set("intensity", 0.8)
	sheep.call("advance", 0.1)
	var sheep_preparing: bool = state.get("preparing")
	check(player.get_current_node() == &"typing" and not sheep_preparing, "working clears preparing and starts typing")
	state.set("state", &"idle")
	state.set("intensity", 0.0)
	sheep.call("set_preparing", 4.0)
	sheep.call("advance", 0.1)
	check(player.get_current_node() == &"thinking", "enters thinking when preparing while idle")
	sheep.call("set_preparing", 0.0)
	sheep.call("advance", 0.1)
	check(player.get_current_node() == &"sit", "cancel returns sheep to sit")
	sheep.call("set_preparing", 0.3)
	for i in 5:
		sheep.call("advance", 0.1)
	check(player.get_current_node() == &"sit", "preparing expires back to sit")
	session.reduced_motion = true
	sheep.call("set_preparing", 4.0)
	sheep.call("advance", 0.1)
	var reduced_preparing: bool = state.get("preparing")
	check(not reduced_preparing, "reduced motion skips preparing")
	session.reduced_motion = previous
	sheep.free()
