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
