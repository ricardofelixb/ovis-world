extends "res://tests/interaction/desktop_case.gd"

const Fixture = preload("res://tests/worlds/test_world_contract.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const START := Vector3(-4, 0, 2)
const CUSHION := Vector3(-4, 0.46, 0)
const APPROACH := Vector3(-4, 0, 0.9)
const VIEW := Transform3D(Basis(Vector3.UP, 1.1), Vector3(-4, 1.12, 0))

class Terrace extends Fixture.SyntheticFloor:
	func is_outdoors(point: Vector3) -> bool:
		return point.x < -1.0 and point.z < 2.2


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
	root.add_child(world)
	world.world_profile().floor_plan = Terrace.new()
	world.add_child(binder)
	binder.mount(session, world, "")
	user.add_child(eye)
	root.add_child(user)
	card.hide()
	root.add_child(card)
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
	peer.frames.clear()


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


func _press(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	root.push_input(event)


func test_walk_to_a_local_seat_and_stand_without_visiting_a_desk() -> void:
	_setup()
	var duck: Array[float] = []
	controls.walk.duck_changed.connect(func(db: float) -> void: duck.append(db))
	controls.advance(0.01)
	controls.advance(0.2)
	var prompt := controls.feedback.find_child("Reticle", true, false).get_node("Action") as Label
	check(prompt.is_visible_in_tree() and prompt.text == "E · Sit", "gaze offers Sit")
	_press(KEY_E)
	check(controls.walk.moving, "even reduced motion approaches on foot")
	for i in 120:
		controls.advance(1.0 / 60.0)
	check(user.global_position.is_equal_approx(APPROACH) and eye.global_transform.is_equal_approx(VIEW), "only the eye moves onto the cushion")
	check(prompt.is_visible_in_tree() and prompt.text == "E · Stand", "the same control stands up")
	check(not controls.walk.seated and not controls.terminal.seated_panel.is_active() and session.focused_agent_key.is_empty(), "not a desk visit")
	_press(KEY_E)
	check(controls.walk.standing and user.global_position.is_equal_approx(APPROACH) and eye.position == controls.walk.STAND, "back on the path")
	check(duck.is_empty(), "outdoor ambience stays up")
	_teardown()
