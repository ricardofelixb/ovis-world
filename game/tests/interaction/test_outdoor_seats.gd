extends "res://tests/interaction/desktop_case.gd"

const Fixture = preload("res://tests/worlds/test_world_contract.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const START := Vector3(-4, 0, 2)
const CUSHION := Vector3(-4, 0.46, 0)
const APPROACH := Vector3(-4, 0, 0.9)
const VIEW := Transform3D(Basis(Vector3.UP, 1.1), Vector3(-4, 1.12, 0))


class Terrace extends Fixture.SyntheticFloor:
	func glass_partitions() -> Array[Rect2]:
		return [Rect2(-3.5, -0.58, 1, 1.16)]

	func is_outdoors(point: Vector3) -> bool:
		return point.x < -1.0 and point.z < 2.2


# Like WorldLoader, the host owns world switching, not Desktop.
class SwitchHost extends Node:
	var requested := false

	func _unhandled_key_input(event: InputEvent) -> void:
		var key := event as InputEventKey
		if key and key.pressed and key.keycode == KEY_F7:
			requested = true


var root: Window
var session: SessionState
var peer := Peer.new()
var world := Fixture.SyntheticWorld.new()
var binder := Binder.new()
var card := Card.new()
var user := Node3D.new()
var eye := Camera3D.new()
var map: RID
var saved: Array


func _setup() -> void:
	root = (Engine.get_main_loop() as SceneTree).root
	session = root.get_node("Session") as SessionState
	saved = [session.link, session.reduced_motion]
	peer.mirror = session.mirror
	peer.state = Peer.State.READY
	peer.host_state = "connected"
	session.link = peer
	session.reduced_motion = true
	user.add_child(eye)
	root.add_child(user)
	card.hide()
	root.add_child(card)
	_mount(true)
	peer.frames.clear()


func _add_seat() -> void:
	world.world_profile().floor_plan = Terrace.new()
	var seat := Node3D.new()
	seat.name = "outdoor_seat_terrace"
	world.get_node("rack").add_child(seat)
	seat.global_position = CUSHION
	var approach := Marker3D.new()
	approach.name = "Approach"
	seat.add_child(approach)
	approach.global_position = APPROACH
	var view := Marker3D.new()
	view.name = "View"
	seat.add_child(view)
	view.global_transform = VIEW


func _mount(outdoors: bool) -> void:
	root.add_child(world)
	if outdoors:
		_add_seat()
	world.add_child(binder)
	binder.mount(session, world, "")
	controls = Desktop.new()
	world.add_child(controls)
	controls.setup(world, user, card, binder)
	controls.set_physics_process(false)
	map = _navigation_map()
	session.mirror.apply({"type":"world.snapshot", "rev":1, "machines":{}, "agents":{}})
	for i in 240:
		controls.advance(1.0 / 60.0)
	check(controls.lift.done, "fixture ready")
	controls.walk.arrive(Transform3D(Basis.IDENTITY, START))
	eye.look_at(CUSHION)


func _teardown() -> void:
	world.free()
	NavigationServer3D.free_rid(map)
	card.free()
	user.free()
	session.link = saved[0]
	session.reduced_motion = saved[1]
	for frame: Dictionary in peer.frames:
		var kind := str(frame.type)
		check(kind != "focus.set" and not kind.begins_with("terminal."), "rest never sends " + kind)


func _press(code: Key, chord := false) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.ctrl_pressed = chord
	event.shift_pressed = chord
	event.pressed = true
	root.push_input(event)


func _button(button: JoyButton) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	root.push_input(event)


func _click() -> void:
	var event := InputEventMouseButton.new()
	event.position = root.get_visible_rect().get_center()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	root.push_input(event)


func _prompt() -> Label:
	return controls.feedback.find_child("Reticle", true, false).get_node("Action") as Label


func _settle() -> void:
	for i in 120:
		controls.advance(1.0 / 60.0)


func test_walk_to_a_local_seat_and_stand_without_visiting_a_desk() -> void:
	_setup()
	var duck: Array[float] = []
	controls.walk.duck_changed.connect(func(db: float) -> void: duck.append(db))
	controls.advance(0.01)
	controls.advance(0.2)
	var prompt := _prompt()
	check(prompt.is_visible_in_tree() and prompt.text == "E · Sit", "gaze offers Sit")
	_press(KEY_E)
	check(controls.walk.moving, "even reduced motion approaches on foot")
	_settle()
	check(user.global_position.is_equal_approx(APPROACH) and eye.global_transform.is_equal_approx(VIEW), "only the eye moves onto the cushion")
	check(prompt.is_visible_in_tree() and prompt.text == "E · Stand", "the same control stands up")
	check(not controls.walk.seated and not controls.terminal.seated_panel.is_active() and session.focused_agent_key.is_empty(), "not a desk visit")
	_press(KEY_E)
	check(controls.walk.standing and user.global_position.is_equal_approx(APPROACH) and eye.position == controls.walk.STAND, "back on the path")
	check(duck.is_empty(), "outdoor ambience stays up")
	_teardown()


func test_rest_owns_look_and_survives_refresh_and_a_round_trip_to_overview() -> void:
	_setup()
	session.reduced_motion = false
	_button(JOY_BUTTON_A)
	binder.changed.emit()
	for i in 120:
		controls.advance(1.0 / 60.0)
		if controls.walk.resting:
			break
	controls.advance(0.3)
	check(controls.walk.resting and eye.global_position.is_equal_approx((APPROACH + controls.walk.STAND).lerp(VIEW.origin, 0.5)), "ease from Approach to View")
	_settle()
	check(eye.global_transform.is_equal_approx(VIEW), "gamepad activation lands on View")
	var motion := InputEventMouseMotion.new()
	motion.screen_relative = Vector2(90, 30)
	root.push_input(motion)
	check(not eye.global_basis.is_equal_approx(VIEW.basis), "mouse turns in place")
	var turned := eye.global_basis
	Input.action_press("look_left")
	controls.advance(0.1)
	Input.action_release("look_left")
	check(not eye.global_basis.is_equal_approx(turned) and eye.global_position.is_equal_approx(VIEW.origin), "look actions turn in place")
	binder.changed.emit()
	_press(KEY_TAB)
	check(controls.walk.resting and not controls.pointer.current, "Tab does not launch a desk tour from a rest seat")
	var pose := eye.global_transform
	session.reduced_motion = true
	_press(KEY_O, true)
	check(controls.overview.visible, "overview takes the view")
	_press(KEY_ESCAPE)
	check(not controls.overview.visible and controls.walk.resting and eye.current and eye.global_transform.is_equal_approx(pose), "overview cancel restores the same view")
	_button(JOY_BUTTON_B)
	check(controls.walk.standing and not card.visible and user.global_position.is_equal_approx(APPROACH), "gamepad cancel stands, not settings")
	_teardown()


func test_pointer_only_offers_a_clear_local_cushion_from_outdoors() -> void:
	_setup()
	var pointer := controls.pointer
	var seat := pointer.hit(eye.global_position, -eye.global_basis.z)
	check(seat != null and seat.action == "Sit" and not seat.tabbable, "a cushion is not a desk tour stop")
	var nearer := Desktop.Target.new(eye.global_position.lerp(CUSHION, 0.5), Vector3.ONE * 0.2)
	pointer.targets.append(nearer)
	check(pointer.hit(eye.global_position, -eye.global_basis.z) == nearer, "a closer target wins")
	pointer.targets.erase(nearer)
	for from: Vector3 in [Vector3(-4, 0, 2.3), Vector3(-2, 0, 0), Vector3(-4, 0, -5)]:
		user.global_position = from
		eye.look_at(CUSHION)
		check(pointer.hit(eye.global_position, -eye.global_basis.z) != seat, "no cushion through a window or from afar: " + str(from))
		_press(KEY_E)
		check(not controls.walk.moving and not controls.walk.resting, "no remote activation")
	user.global_position = Vector3(-2, 0, 0.6)
	eye.look_at(CUSHION)
	check(pointer.hit(eye.global_position, -eye.global_basis.z) == seat, "cushion center clears the jamb")
	eye.look_at(CUSHION + Vector3(0.4, 0, -0.32))
	check(pointer.hit(eye.global_position, -eye.global_basis.z) != seat, "the actual ray to the far corner crosses glass")
	user.global_position = Vector3(-4, 0, 2.3)
	eye.look_at(CUSHION)
	var behind := Desktop.Target.new(eye.global_position.lerp(CUSHION, 1.25), Vector3.ONE * 0.2)
	pointer.targets.append(behind)
	check(pointer.hit(eye.global_position, -eye.global_basis.z) == behind, "an unavailable cushion does not mask another target")
	pointer.select(seat)
	pointer.activate()
	check(not controls.walk.moving, "activation rechecks a stale selection")
	_teardown()


func test_interrupt_a_click_approach_and_stand_before_walking_away() -> void:
	_setup()
	_click()
	controls.advance(0.1)
	check(controls.walk.moving, "click walks to the cushion")
	_press(KEY_ESCAPE)
	binder.changed.emit()
	_settle()
	check(not controls.walk.moving and controls.walk.standing and not controls.pointer.current and not card.visible, "cancel drops the seat selection and route")
	var comfort := session.comfort
	var previous: Key = comfort.keys.interact
	comfort.remap("interact", KEY_G)
	_press(KEY_E)
	check(not controls.walk.moving, "old binding is inactive")
	_press(KEY_G)
	_settle()
	check(controls.walk.resting and _prompt().text == "G · Stand", "rest uses the player's binding")
	comfort.remap("interact", previous)
	Input.action_press("forward")
	controls.advance(0.1)
	Input.action_release("forward")
	_settle()
	check(controls.walk.standing and user.global_position.is_equal_approx(APPROACH), "a movement tap stands at Approach instead of dragging the seated camera away")
	eye.look_at(CUSHION)
	_click()
	_settle()
	check(controls.walk.resting, "click can sit again from Approach")
	_click()
	_settle()
	check(controls.walk.standing and eye.position == controls.walk.STAND, "click stands without walking to the background")
	_teardown()


func test_switch_world_during_rest_resets_the_shared_eye_and_drops_optional_targets() -> void:
	var host := SwitchHost.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(host)
	_setup()
	_press(KEY_ENTER)
	_settle()
	check(controls.walk.resting, "Enter rests")
	_press(KEY_F7)
	check(host.requested, "world switch shortcut reaches the host")
	session.reduced_motion = false
	root.remove_child(world)
	check(eye.transform.is_equal_approx(Transform3D(Basis.IDENTITY, controls.walk.STAND)) and eye.fov == 75, "teardown resets the shared lens and camera")
	world.free()
	NavigationServer3D.free_rid(map)
	world = Fixture.SyntheticWorld.new()
	binder = Binder.new()
	session.reduced_motion = true
	_mount(false)
	binder.changed.emit()
	_press(KEY_E)
	_settle()
	check(controls.walk.standing and user.global_position == START and not controls.pointer.hit(eye.global_position, -eye.global_basis.z), "same gaze in a world without seat markers is unchanged")
	host.free()
	_teardown()
