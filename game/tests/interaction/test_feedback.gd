extends "res://tests/case.gd"

const Feedback = preload("res://core/interaction/feedback.gd")
const SessionState = preload("res://core/session.gd")


func test_gaze_settles_once_and_cancels_on_suppression() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var prefs := (tree.root.get_node("Session") as SessionState).comfort
	var previous := prefs.enabled("reduce_motion")
	prefs.values.reduce_motion = false
	var feedback := Feedback.new()
	tree.root.add_child(feedback)
	feedback.setup(prefs)
	var dot := feedback.find_child("Reticle", true, false) as Control
	var action := dot.get_node("Action") as Label
	feedback.aim(true, "")
	check(dot.visible and not action.visible and not dot.is_processing(), "idle dot")
	feedback.aim(true, "Browse agents")
	check(action.visible and dot.is_processing(), "acquisition starts immediately")
	var start := action.position.y
	for frame in 24:
		feedback.aim(true, "Browse agents")
		if dot.is_processing():
			dot._process(1.0 / 60)
	check(action.position.y != start and not dot.is_processing(), "repeated aim allows motion to settle")
	feedback.aim(true, "Settings")
	check(dot.is_processing() and action.text.ends_with(" · Settings"), "a new action transitions in place")
	prefs.values.reduce_motion = true
	feedback.aim(true, "Settings")
	check(not dot.is_processing() and action.modulate.a == 1, "reduce motion finishes the transition")
	feedback.aim(true, "Sit down")
	check(not dot.is_processing() and action.visible, "reduced motion stays still on changes")
	prefs.values.reduce_motion = false
	feedback.aim(true, "")
	check(not action.visible and dot.is_processing(), "loss releases the ring without a stale action")
	feedback.aim(false, "")
	check(not dot.visible and not dot.is_processing(), "suppression cancels all motion")
	feedback.free()
	prefs.values.reduce_motion = previous
