extends "res://tests/case.gd"

const Feedback = preload("res://core/interaction/feedback.gd")
const Footsteps = preload("res://core/audio/footsteps.gd")
const Walk = preload("res://core/interaction/walk.gd")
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
	for size: Vector2i in [Vector2i(320, 200), Vector2i(1536, 864), Vector2i(2560, 1440)]:
		view.size = size
		var rect := action.get_global_rect()
		check(view.get_visible_rect().encloses(rect), "prompt fits " + str(size))
		check(not rect.intersects(feedback._caption.get_global_rect()), "keep the caption readable")
		check(absf(rect.get_center().x - size.x * 0.5) <= 1, "centered on resize")
		if cap:
			check(rect.encloses(cap.get_global_rect()), "key fits inside prompt")
		if size == Vector2i(1536, 864):
			check(rect.size.y >= 24.0 and rect.size.y <= 30.0, "slim banner height at 1x scale: " + str(rect.size))
			check(rect.size.x <= 360.0, "narrow banner width at 1x scale: " + str(rect.size))
	for node in feedback.find_children("*", "Control", true, false):
		check((node as Control).mouse_filter == Control.MOUSE_FILTER_IGNORE, "pass through input")
	view.free()
	prefs.keys.interact = original


func test_click_does_not_interrupt_footstep_voices_and_surface_play_delegates() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var prefs := (tree.root.get_node("Session") as SessionState).comfort
	var feedback := Feedback.new()
	tree.root.add_child(feedback)
	feedback.setup(prefs)
	feedback.play_step("oak", Footsteps.WALK_INTENSITY)
	var step_voice := feedback.footsteps.last_voice
	var step_stream := step_voice.stream
	check(step_voice != null and step_stream != null, "step assigns pooled voice")
	check(feedback.footsteps.last_surface == "oak", "tracks oak surface")
	check(feedback.footsteps.last_gait == Footsteps.GAIT_WALK, "walk intensity uses walk gait")
	feedback.play("click")
	var click_stream := feedback._click.stream
	check(click_stream != null, "click loads its own stream")
	check(feedback._click.bus == &"Foley", "click uses Foley bus")
	check(feedback._click != step_voice and feedback._click != feedback._hover, "click has dedicated player")
	check(not (feedback._click in feedback.footsteps.voices()), "click is separate from footstep pool")
	check(step_voice.stream == step_stream, "click never overwrites active footstep voice")
	feedback.play("travertine")
	check(feedback.footsteps.last_surface == "travertine", "play(surface) delegates to footsteps")
	check(feedback.footsteps.last_gait == Footsteps.GAIT_WALK, "play(surface) defaults to walk gait")
	check(feedback._click.stream == click_stream, "play(surface) leaves click player untouched")
	feedback.play_step("rug", 1.0)
	check(feedback.footsteps.last_surface == "rug", "play_step plays rug")
	check(feedback.footsteps.last_gait == Footsteps.GAIT_SPRINT, "sprint intensity uses sprint gait")
	feedback.free()


func test_walk_step_intensity_maps_ease_walk_and_sprint() -> void:
	var walk := Walk.new()
	check(is_equal_approx(walk.step_intensity, Footsteps.WALK_INTENSITY), "default step intensity is steady walk")
	var slow := Walk.intensity_for_speed(Walk.SPEED * 0.5)
	var steady := Walk.intensity_for_speed(Walk.SPEED)
	var sprint := Walk.intensity_for_speed(Walk.SPRINT_SPEED)
	check(slow >= 0.25 and slow <= 0.45, "ease intensity stays soft")
	check(is_equal_approx(steady, 0.55), "steady walk intensity is 0.55")
	check(is_equal_approx(sprint, 1.0), "sprint intensity reaches 1.0")
	check(Walk.intensity_for_speed(0.0) >= 0.0 and Walk.intensity_for_speed(0.0) < slow, "zero speed is softest")
	check(is_equal_approx(Walk.intensity_for_speed(Walk.SPRINT_SPEED * 2.0), 1.0), "clamps above sprint speed")
	walk.free()


func test_caption_space_only_reserved_when_captions_enabled() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var prefs := (tree.root.get_node("Session") as SessionState).comfort
	var feedback := Feedback.new()
	tree.root.add_child(feedback)
	feedback.setup(prefs)
	var previous := prefs.enabled("captions")
	prefs.values.captions = false
	prefs.changed.emit()
	check(feedback.caption_space() == 0, "no space reserved without captions")
	prefs.values.captions = true
	prefs.changed.emit()
	check(feedback.caption_space() > 0, "keep room for audio captions")
	prefs.values.captions = previous
	prefs.changed.emit()
	feedback.free()


func test_corner_hint_uses_interact_binding_and_bottom_right_anchor() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var prefs := (tree.root.get_node("Session") as SessionState).comfort
	var original: Key = prefs.keys.interact
	var view := SubViewport.new()
	view.size = Vector2i(1536, 864)
	tree.root.add_child(view)
	var feedback := Feedback.new()
	view.add_child(feedback)
	feedback.setup(prefs)
	var hint := feedback.find_child("CornerHint", true, false) as Label
	check(hint != null and not hint.visible, "corner hint starts hidden")
	check(hint.mouse_filter == Control.MOUSE_FILTER_IGNORE, "corner hint ignores mouse input")
	prefs.keys.interact = KEY_E
	feedback.corner_hint(true)
	check(hint.visible and hint.text == "[E] to enter", "shows developer-style interact hint")
	prefs.keys.interact = KEY_F
	feedback.corner_hint(true)
	check(hint.visible and hint.text == "[F] to enter", "picks up remapped interact key")
	feedback.corner_hint(false)
	check(not hint.visible, "hides cleanly when gaze leaves")
	view.free()
	prefs.keys.interact = original
