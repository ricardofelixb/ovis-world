extends "res://tests/interaction/desktop_case.gd"

const Walk = preload("res://core/interaction/walk.gd")
const MotionBlur = preload("res://core/interaction/motion_blur.gd")


class Moment extends RefCounted:
	var height: float
	var side: float
	var roll: float
	var phase: float
	var foot: int
	var moved: float


func _make_walk() -> Array:
	var host := Node3D.new()
	var body := Node3D.new()
	var eye := Camera3D.new()
	body.add_child(eye)
	host.add_child(body)
	var walk := Walk.new()
	host.add_child(walk)
	walk.setup(body, eye)
	return [host, walk, eye]


func test_arrow_look_eases_in_and_out_and_respects_reduced_motion() -> void:
	var rig := _make_walk()
	var host: Node3D = rig[0]
	var walk: Walk = rig[1]
	var eye: Camera3D = rig[2]
	var dt := 1.0 / 60.0
	var raw_step := Walk.LOOK_SPEED * dt

	walk.step_look(dt, Vector2(1.0, 0.0), false)
	var first := -eye.rotation.y
	check(first > 0.0 and first < raw_step * 0.5, "arrow turn eases in on first frame")

	var prev := eye.rotation.y
	for _i in 20:
		prev = eye.rotation.y
		walk.step_look(dt, Vector2(1.0, 0.0), false)
	var steady := prev - eye.rotation.y
	check(steady > first and steady <= raw_step * 1.01, "arrow turn ramps up toward steady speed")

	var before_release := eye.rotation.y
	walk.step_look(dt, Vector2.ZERO, false)
	var coast := before_release - eye.rotation.y
	check(coast > 0.0 and coast < steady, "arrow release coasts down smoothly")
	for _i in 45:
		walk.step_look(dt, Vector2.ZERO, false)
	var settled := eye.rotation.y
	walk.step_look(dt, Vector2.ZERO, false)
	check(eye.rotation.y == settled, "arrow coast settles completely to rest")

	eye.rotation = Vector3.ZERO
	walk.step_look(dt, Vector2(1.0, 0.0), true)
	check(is_equal_approx(-eye.rotation.y, raw_step), "reduced motion applies arrow turn immediately")
	var snapped := eye.rotation.y
	walk.step_look(dt, Vector2.ZERO, true)
	check(eye.rotation.y == snapped, "reduced motion stops with zero coasting")
	host.free()


func test_pitch_is_slower_and_eases_more_gently_than_yaw() -> void:
	var rig := _make_walk()
	var host: Node3D = rig[0]
	var walk: Walk = rig[1]
	var eye: Camera3D = rig[2]
	var dt := 1.0 / 60.0
	var stick := Vector2(0.5, 0.5)
	var yaw_step := 1.75 * stick.x * dt
	var pitch_step := 1.1 * stick.y * dt

	walk.step_look(dt, stick)
	var yaw_gain := -eye.rotation.y / yaw_step
	var pitch_gain := -eye.rotation.x / pitch_step
	check(is_equal_approx(yaw_gain, 1.0 - exp(-14.0 * dt)), "yaw keeps its acceleration")
	check(pitch_gain > 0 and pitch_gain < yaw_gain, "pitch builds speed more gradually")

	var before := eye.rotation
	walk.step_look(dt, stick, true)
	check(is_equal_approx(before.y - eye.rotation.y, yaw_step)
		and is_equal_approx(before.x - eye.rotation.x, pitch_step), "instant look uses each axis speed")
	before = eye.rotation
	walk.step_look(dt, Vector2.ZERO)
	var yaw_coast := (before.y - eye.rotation.y) / yaw_step
	var pitch_coast := (before.x - eye.rotation.x) / pitch_step
	check(is_equal_approx(yaw_coast, exp(-18.0 * dt)), "yaw keeps its deceleration")
	check(pitch_coast > yaw_coast and pitch_coast < 1.0, "pitch eases out more gradually")
	before = eye.rotation
	walk.step_look(dt, Vector2.ZERO, true)
	check(eye.rotation == before, "reduced motion cancels both axes without coasting")
	host.free()


func test_direct_look_and_stop_clear_arrow_momentum_and_clamp_pitch() -> void:
	var rig := _make_walk()
	var host: Node3D = rig[0]
	var walk: Walk = rig[1]
	var eye: Camera3D = rig[2]
	var dt := 1.0 / 60.0

	for _i in 15:
		walk.step_look(dt, Vector2(1.0, 0.0), false)
	walk.look(Vector2(0.1, 0.0))
	var after_mouse := eye.rotation.y
	walk.step_look(dt, Vector2.ZERO, false)
	check(eye.rotation.y == after_mouse, "direct mouse look clears prior arrow coast")

	walk.look(Vector2(0.0, -0.5))
	check(is_equal_approx(eye.rotation.x, 0.5), "mouse pitch remains one to one")
	for _i in 60:
		walk.step_look(dt, Vector2(0.0, -1.0), false)
	check(is_equal_approx(eye.rotation.x, 1.4), "pitch clamps cleanly at upper limit")
	walk.step_look(dt, Vector2(0.0, 1.0), false)
	check(eye.rotation.x < 1.4, "turning back from pitch limit responds right away")

	for _i in 10:
		walk.step_look(dt, Vector2(1.0, 0.0), false)
	walk.stop()
	var after_stop := eye.rotation.y
	walk.step_look(dt, Vector2.ZERO, false)
	check(eye.rotation.y == after_stop, "stop clears look momentum")
	host.free()


func test_walking_with_wasd_does_not_reset_arrow_turn_acceleration() -> void:
	var rig := _make_walk()
	var host: Node3D = rig[0]
	var walk: Walk = rig[1]
	var eye: Camera3D = rig[2]
	(Engine.get_main_loop() as SceneTree).root.add_child(host)
	var dt := 1.0 / 60.0
	var raw_step := Walk.LOOK_SPEED * dt

	var prev := eye.rotation.y
	for _i in 20:
		# Desktop calls leave() via _cancel() and walk.step() calls leave() whenever WASD is held.
		walk.leave()
		prev = eye.rotation.y
		walk.step_look(dt, Vector2(1.0, 0.0), false)
		walk.step(dt, Vector2(0.0, -1.0))
	var steady := prev - eye.rotation.y
	check(steady > raw_step * 0.85, "arrow turning reaches full speed while walking with WASD")

	var before_release := eye.rotation.y
	walk.leave()
	walk.step_look(dt, Vector2.ZERO, false)
	walk.step(dt, Vector2(0.0, -1.0))
	check(before_release - eye.rotation.y > 0.0, "arrow release still coasts smoothly while walking")
	host.free()


func _mount_roaming() -> Loader:
	var loader := Loader.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(loader)
	loader.switch_to(&"meridian")
	var card := Card.new()
	card.hide()
	loader.add_child(card)
	controls = Desktop.new()
	loader.world.add_child(controls)
	controls.setup(loader.world, loader.user, card, loader.binder)
	controls.advance(2.25)
	controls.advance(1.5)
	return loader


func test_shift_builds_up_to_a_run_and_eases_back_to_a_walk() -> void:
	var loader := _mount_roaming()
	var map := _navigation_map()
	var walk := controls.walk
	walk.step(0.25, Vector2.UP)
	check(is_equal_approx(walk.velocity.length(), Walk.SPEED), "starts at walking speed")
	for sprint: bool in [true, false]:
		for fraction: float in [0.15625, 0.5, 0.84375, 1.0]:
			walk.step((Walk.RUN_UP_SECONDS if sprint else Walk.RUN_DOWN_SECONDS) / 4.0, Vector2.UP, sprint)
			var speed := lerpf(Walk.SPEED, Walk.SPRINT_SPEED, fraction if sprint else 1.0 - fraction)
			check(is_equal_approx(walk.velocity.length(), speed), "sprint follows the S-curve at %s" % speed)
	controls.free()
	loader.free()
	NavigationServer3D.free_rid(map)


func _shift(pressed: bool) -> void:
	var key := InputEventKey.new()
	key.keycode = KEY_SHIFT
	key.location = KEY_LOCATION_LEFT
	key.pressed = pressed
	Input.parse_input_event(key)
	Input.flush_buffered_events()


func test_sprint_fov_follows_speed_and_resets_on_release_menu_and_reduced_motion() -> void:
	var loader := _mount_roaming()
	var map := _navigation_map()
	var walk := controls.walk
	var saved_reduced := walk.session.reduced_motion
	walk.session.reduced_motion = false
	walk.fov = 73.0
	Input.action_press("forward")
	controls.advance(0.5)
	_shift(true)
	controls.advance(0.125)
	var onset := walk.eye.fov - walk.fov
	check(onset > 0.0 and onset < 0.6, "sprint lens eases in gently at onset")
	controls.advance(Walk.RUN_UP_SECONDS / 2.0 - 0.125)
	check(is_equal_approx(walk.eye.fov, walk.fov + 2.0), "sprint lens reaches halfway smoothly at mid-curve")
	controls.advance(Walk.RUN_UP_SECONDS / 2.0)
	check(is_equal_approx(walk.eye.fov, walk.fov + 4.0), "full sprint widens the configured lens")
	_shift(false)
	controls.advance(Walk.RUN_DOWN_SECONDS / 2.0)
	check(is_equal_approx(walk.eye.fov, walk.fov + 2.0), "lens eases back smoothly on Shift release")
	controls.advance(Walk.RUN_DOWN_SECONDS / 2.0)
	check(walk.eye.fov == walk.fov, "walking restores the configured lens exactly")

	_shift(true)
	controls.advance(Walk.RUN_UP_SECONDS)
	controls.picker.show()
	controls.advance(0.01)
	check(walk.eye.fov == walk.fov and walk.velocity == Vector3.ZERO, "menu clears sprint and its lens")
	controls.picker.hide()
	controls.advance(0.125)
	check(walk.eye.fov > walk.fov and walk.eye.fov < walk.fov + 0.6, "sprint lens starts fresh after a menu")
	walk.session.reduced_motion = true
	controls.advance(Walk.RUN_UP_SECONDS)
	check(walk.eye.fov == walk.fov and is_equal_approx(walk.velocity.length(), Walk.SPRINT_SPEED),
		"reduced motion suppresses the lens change without slowing sprint")
	_shift(false)
	Input.action_release("forward")
	walk.session.reduced_motion = saved_reduced
	controls.free()
	loader.free()
	NavigationServer3D.free_rid(map)


# Step at 60 FPS and record the eye, the pace and every landing.
func _travel(walk: Walk, seconds: float, stick: Vector2, sprint: bool, trace: Array[Moment]) -> void:
	for i in roundi(seconds * 60.0):
		var before := walk.body.global_position
		walk.step(1.0 / 60.0, stick, sprint)
		var now := Moment.new()
		now.height = walk.eye.position.y - Walk.STAND.y
		now.side = walk.eye.position.z
		now.roll = walk.eye.rotation.z
		now.phase = walk._phase
		now.foot = walk.foot
		now.moved = before.distance_to(walk.body.global_position)
		trace.append(now)


func _landings(trace: Array[Moment]) -> int:
	var count := 0
	for i in range(1, trace.size()):
		if trace[i].foot != trace[i - 1].foot:
			count += 1
	return count


func test_running_has_a_joggers_cadence_heave_and_run_out() -> void:
	var loader := _mount_roaming()
	var map := _navigation_map()
	var walk := controls.walk
	var saved_reduced := walk.session.reduced_motion
	walk.session.reduced_motion = false
	# The long aisle past the glass studios, facing east.
	walk.arrive(Transform3D(Basis(Vector3.UP, -PI / 2.0), Vector3(-28, 0, 4.3)))
	var trace: Array[Moment] = []
	_travel(walk, Walk.RUN_UP_SECONDS + 0.5, Vector2.UP, true, trace)
	trace.clear()
	_travel(walk, 4.0, Vector2.UP, true, trace)
	var landings := _landings(trace)
	check(landings >= 10 and landings <= 12, "a jog lands 150 to 180 times a minute, got %d in 4 s" % landings)
	var highest := -1.0
	var lowest := 1.0
	for now in trace:
		highest = maxf(highest, now.height)
		lowest = minf(lowest, now.height)
	var heave := highest - lowest
	check(heave > 0.045 and heave < 0.07, "the body rises and falls about 5.5 cm, got %.3f" % heave)
	for i in range(1, trace.size()):
		check(absf(trace[i].height - trace[i - 1].height) < 0.012, "the eye never jumps")
		check(absf(trace[i].side - trace[i - 1].side) < 0.004, "the sway never jumps")
		if trace[i].foot != trace[i - 1].foot:
			check(trace[i].phase < 0.2 and absf(trace[i].height) < 0.012, "each landing sounds as the foot meets the floor")

	var stop: Array[Moment] = []
	_travel(walk, 1.6, Vector2.ZERO, false, stop)
	var distance := 0.0
	for now in stop:
		distance += now.moved
	check(distance > 0.5 and distance < 1.3, "a runner needs a couple of steps to stop, got %.2f m" % distance)
	check(_landings(stop) in [1, 2, 3], "pulls up in a few steps and plants the last foot")
	check(walk.eye.position == Walk.STAND and walk.eye.rotation.z == 0.0, "stands level again")

	walk.body.global_position = Vector3(-28, 0, 4.3)
	trace.clear()
	_travel(walk, 0.5, Vector2.UP, false, trace)
	trace.clear()
	_travel(walk, 6.0, Vector2.UP, false, trace)
	landings = _landings(trace)
	check(landings in [10, 11, 12], "a relaxed walk lands about 110 times a minute, got %d in 6 s" % landings)
	# Release at several points of the step. None may leave a late footfall.
	for hold: float in [1.0, 1.1, 1.2, 1.3, 1.4]:
		_travel(walk, hold, Vector2.UP, false, trace)
		trace.clear()
		_travel(walk, 1.0, Vector2.ZERO, false, trace)
		for i in range(1, trace.size()):
			check(trace[i].moved > 0.0 or trace[i].foot == trace[i - 1].foot, "no step follows once a walk has stopped")

	walk.session.reduced_motion = true
	trace.clear()
	_travel(walk, 1.5, Vector2.UP, true, trace)
	for now in trace:
		check(now.height == 0.0 and now.side == 0.0 and now.roll == 0.0, "reduced motion keeps the head still")
	check(_landings(trace) > 2, "reduced motion still sounds each step")
	walk.session.reduced_motion = saved_reduced
	controls.free()
	loader.free()
	NavigationServer3D.free_rid(map)


func test_run_height_follows_a_body_in_stance_and_flight() -> void:
	check(is_zero_approx(Walk.run_height(0.0)) and is_zero_approx(Walk.run_height(Walk.CONTACT)), "level at landing and take-off")
	check(Walk.run_height(Walk.CONTACT / 2.0) < -0.05, "the leg compresses under the body")
	check(Walk.run_height((1.0 + Walk.CONTACT) / 2.0) > 0.015, "both feet leave the floor")
	var e := 0.0005
	for seam: float in [0.0, Walk.CONTACT]:
		var before := (Walk.run_height(1.0 if seam == 0.0 else seam) - Walk.run_height((1.0 if seam == 0.0 else seam) - e)) / e
		var after := (Walk.run_height(seam + e) - Walk.run_height(seam)) / e
		check(absf(before - after) < 0.01, "speed carries through landing and take-off")


func _make_motion_blur() -> Array:
	var view := SubViewport.new()
	view.size = Vector2i(1280, 720)
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	var eye := Camera3D.new()
	eye.fov = 80.0
	view.add_child(eye)
	eye.make_current()
	var blur := MotionBlur.new()
	view.add_child(blur)
	blur.setup(eye)
	return [view, eye, blur]


func test_motion_blur_stays_steady_across_frame_rates() -> void:
	var rig := _make_motion_blur()
	var view: SubViewport = rig[0]
	var eye: Camera3D = rig[1]
	var blur: MotionBlur = rig[2]
	var expected := 0.008575  # 1.75 rad/s at strength 35.
	for deltas: Array in [
		[1.0 / 15.0], [1.0 / 60.0], [1.0 / 144.0], [1.0 / 200.0],
		[1.0 / 240.0], [1.0 / 400.0], [1.0 / 1000.0], [0.0045, 0.0057, 0.0050],
	]:
		blur.reset()
		eye.rotation.y = 0.0
		blur.advance(1.0 / 60.0, 35, true)  # Seed the initial camera pose.
		var elapsed := 0.0
		var worst_error := 0.0
		while elapsed < 0.5:
			for dt: float in deltas:
				elapsed += dt
				eye.rotation.y = 1.75 * elapsed
				blur.advance(dt, 35, true)
				if elapsed >= 0.25:  # Let velocity smoothing settle.
					worst_error = maxf(worst_error, absf(blur.active_angle - expected))
		check(worst_error <= expected * 0.03, "blur at deltas %s deviated by %s" % [deltas, worst_error])
	view.free()


func test_motion_blur_tracks_camera_rotation_and_hides_when_idle_or_disabled() -> void:
	var rig := _make_motion_blur()
	var view: SubViewport = rig[0]
	var eye: Camera3D = rig[1]
	var blur: MotionBlur = rig[2]
	check(blur.layer == -1, "motion blur sits below HUD and menus")
	var dt := 1.0 / 60.0
	blur.advance(dt, 35, true)
	check(not blur.is_active(), "first frame seeds basis without blurring")
	blur.advance(dt, 35, true)
	check(not blur.is_active() and blur.active_angle == 0.0, "stationary camera hides blur pass")

	for _i in 6:
		eye.rotation.y += 1.75 * dt
		blur.advance(dt, 35, true)
	check(blur.is_active() and blur.active_angle > 0.0, "head turn enables blur pass")
	var angle_35 := blur.active_angle

	eye.rotation.y += 1.75 * dt
	blur.advance(dt, 70, true)
	check(blur.active_angle > angle_35, "higher strength increases shutter blur")

	for _i in 15:
		blur.advance(dt, 70, true)
	check(not blur.is_active() and blur.active_angle == 0.0, "stopping turn settles and hides blur pass")

	eye.rotation.y += 1.75 * dt
	blur.advance(dt, 0, true)
	check(not blur.is_active(), "strength 0 disables blur")

	eye.rotation.y += 1.75 * dt
	blur.advance(dt, 50, false)
	check(not blur.is_active(), "disallowed state disables blur")

	blur.advance(dt, 50, true)
	eye.rotation.y += PI * 0.5
	blur.advance(dt, 50, true)
	check(not blur.is_active(), "large camera cut never triggers a blur flash")
	view.free()
