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
	check(not dot.has_method("_draw") and dot.draw.get_connections().is_empty(), "reticle draws no crosshair")
	feedback.aim(true, "")
	check(dot.visible and not action.visible and not dot.is_processing(), "idle reticle")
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
	feedback.aim(true, "Browse agents")
	check(action.visible and dot.is_processing(), "new target restarts transition")
	feedback.aim(true, "")
	check(dot.visible and not action.visible and not dot.is_processing(), "loss hides the action immediately without processing")
	feedback.aim(true, "Settings")
	check(action.visible and dot.is_processing(), "re-acquiring after loss animates cleanly")
	feedback.aim(false, "")
	check(not dot.visible and not action.visible and not dot.is_processing(), "suppression cancels all motion")
	feedback.free()
	prefs.values.reduce_motion = previous


func test_rebound_prompt_fits_the_view_without_losing_the_action() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var prefs := (tree.root.get_node("Session") as SessionState).comfort
	var original: Key = prefs.keys.interact
	var view := SubViewport.new()
	view.size = Vector2i(320, 200)
	tree.root.add_child(view)
	var feedback := Feedback.new()
	view.add_child(feedback)
	feedback.setup(prefs)
	var action := feedback.find_child("Action", true, false) as Label
	feedback.caption("[Lift chime]")
	var target := "Open [draft] · Zoë\n" + "long-name".repeat(50)
	feedback.aim(true, target)
	prefs.keys.interact = KEY_PRINT
	feedback.aim(true, target)
	var key := OS.get_keycode_string(KEY_PRINT)
	check(action.text == key + " · " + target, "same target picks up the new binding verbatim")
	var cap := action.get_node_or_null("Key") as Label
	check(cap != null and cap.text == key, "cap matches the binding")
	for size: Vector2i in [Vector2i(320, 200), Vector2i(2560, 1440)]:
		view.size = size
		var rect := action.get_global_rect()
		check(view.get_visible_rect().encloses(rect), "prompt fits " + str(size))
		check(not rect.intersects(feedback._caption.get_global_rect()), "keep the caption readable")
		check(absf(rect.get_center().x - size.x * 0.5) <= 1, "centered on resize")
		if cap:
			check(rect.encloses(cap.get_global_rect()), "key fits inside prompt")
	for node in feedback.find_children("*", "Control", true, false):
		check((node as Control).mouse_filter == Control.MOUSE_FILTER_IGNORE, "pass through input")
	view.free()
	prefs.keys.interact = original
