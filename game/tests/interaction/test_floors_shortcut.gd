extends "res://tests/case.gd"

const Desktop = preload("res://core/interaction/desktop.gd")
const Loader = preload("res://core/world_loader.gd")
const Card = preload("res://core/settings/graphics_card.gd")
const SessionState = preload("res://core/session.gd")
const WorldContract = preload("res://core/world_contract.gd")
const Peer = preload("res://tests/interaction/speech-interrupt.gd").Peer
const Mirror = preload("res://core/mirror/mirror.gd")
const STEP := 1.0 / 60.0
const ROSTER := {
	"a":{"key":"a", "label":"Atlas", "machineId":"m1", "workspaceId":"w1", "workspaceLabel":"Garden",
		"paneId":"p1", "terminalId":"t1", "agentKind":"pi", "freshness":"live"},
	"b":{"key":"b", "label":"Beryl", "machineId":"m2", "workspaceId":"w2", "workspaceLabel":"Orchard",
		"paneId":"p2", "terminalId":"t2", "agentKind":"pi", "freshness":"live"},
}

var root: Window
var session: SessionState
var peer: Peer
var loader: Loader
var card: Card
var controls: Desktop
var _saved_link: SessionState.Link
var _saved_mirror: Mirror
var _saved_reduced: bool


func _chord(echo := false) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = KEY_F
	key.ctrl_pressed = true
	key.shift_pressed = true
	key.pressed = true
	key.echo = echo
	return key


func _key(code: Key) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = code
	key.pressed = true
	return key


func _has_terminal_key(frames: Array) -> bool:
	for frame: Dictionary in frames:
		if frame.get("type") == "terminal.key":
			return true
	return false


func _mount() -> void:
	root = (Engine.get_main_loop() as SceneTree).root
	session = root.get_node("Session") as SessionState
	_saved_link = session.link
	_saved_mirror = session.mirror
	_saved_reduced = session.reduced_motion
	peer = Peer.new()
	peer.mirror = session.mirror
	peer.state = Peer.State.READY
	peer.host_state = "connected"
	session.link = peer
	session.reduced_motion = true
	loader = Loader.new()
	root.add_child(loader)
	card = Card.new()
	card.hide()
	root.add_child(card)
	loader.switch_to(&"meridian")
	controls = Desktop.new()
	loader.world.add_child(controls)
	controls.setup(loader.world, loader.user, card, loader.binder)
	controls.set_physics_process(false)
	_snapshot()
	_advance(4.0)
	check(controls.lift.done and loader.binder.floors.size() == 2, "two floors ready after arrival")


func _unmount() -> void:
	controls.free()
	card.free()
	loader.free()
	session.reduced_motion = _saved_reduced
	session.link = _saved_link
	session.mirror = _saved_mirror
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":{}, "agents":{}})


func _snapshot() -> void:
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1,
		"machines":{"m1":{"name":"Sky", "state":"connected", "freshness":"live", "drive":true},
			"m2":{"name":"West", "state":"connected", "freshness":"live", "drive":true}},
		"agents":ROSTER.duplicate(true)})


func _advance(seconds: float) -> void:
	for _i in roundi(seconds / STEP):
		controls.advance(STEP)


# Somewhere across the room, turned away and looking down.
func _wander() -> void:
	controls.walk.body.global_position = Vector3(3.0, 0, -2.5)
	controls.walk.eye.rotation = Vector3(-0.4, 1.1, 0)


func _pose() -> Array[Transform3D]:
	return [controls.walk.body.global_transform, controls.walk.eye.global_transform]


func _choose(down: bool) -> void:
	root.push_input(_key(KEY_DOWN if down else KEY_UP))
	root.push_input(_key(KEY_ENTER))


# Standing at the lift entrance, level and facing into the room like the first arrival.
func _check_arrival(label: String) -> void:
	var walk := controls.walk
	var anchor := WorldContract.find_anchor(loader.world, "arrival")
	check(walk.body.global_transform.is_equal_approx(anchor.global_transform), label + ": body at arrival anchor")
	check(walk.eye.transform.is_equal_approx(Transform3D(Basis.IDENTITY, walk.STAND)),
		label + ": eye at standing height, level, no extra yaw")
	check((-walk.eye.global_basis.z).is_equal_approx(-anchor.global_basis.z), label + ": facing into the room")
	check(walk.standing and not walk.seated and not walk.moving and walk.eye.fov == walk.fov, label + ": standing still")


func _seat() -> void:
	controls.pointer.select(null)
	root.push_input(_key(KEY_TAB))
	controls._goal = controls.pointer.current
	# Seat from the desk's approach, where a walk or visit would leave the body.
	controls.walk.body.global_position = controls._goal.approach
	controls._arrived()
	check(controls.walk.seated and session.focused_agent_key == "a", "seated at Atlas on floor 1")
	peer.received.emit({"type":"terminal.state", "agent_key":"a", "ready":true, "input_id":"grant"})


func test_ctrl_shift_f_opens_and_toggles_floors_menu_while_roaming_and_seated() -> void:
	_mount()
	var reticle := controls.feedback.find_child("Reticle", true, false) as Control
	check(reticle.is_visible_in_tree(), "reticle visible while roaming")

	# Roaming: Ctrl+Shift+F opens picker and hides reticle; echo stays open; second press closes.
	root.push_input(_chord())
	check(controls.picker.visible and not reticle.is_visible_in_tree(), "Ctrl+Shift+F opens picker while roaming")
	root.push_input(_chord(true))
	check(controls.picker.visible, "echo Ctrl+Shift+F does not immediately close picker")
	root.push_input(_chord())
	check(not controls.picker.visible and reticle.is_visible_in_tree(), "second Ctrl+Shift+F toggles picker closed")

	# Settings modal blocks Ctrl+Shift+F from stacking underneath it.
	card.show()
	root.push_input(_chord())
	check(not controls.picker.visible, "Ctrl+Shift+F does not open under Settings")
	card.hide()

	# Seated at a live terminal: Ctrl+Shift+F opens without leaking keys to the PTY.
	_seat()
	peer.frames.clear()
	root.push_input(_chord())
	check(controls.picker.visible and controls.walk.seated, "Ctrl+Shift+F opens picker while seated")
	check(not _has_terminal_key(peer.frames), "Ctrl+Shift+F never sends a key to the terminal")

	# Toggling closed with Ctrl+Shift+F or Escape keeps the user seated at the terminal.
	root.push_input(_chord())
	check(not controls.picker.visible and controls.walk.seated and session.focused_agent_key == "a",
		"toggling picker closed keeps user seated")
	root.push_input(_chord())
	root.push_input(_key(KEY_ESCAPE))
	check(not controls.picker.visible and controls.walk.seated and session.focused_agent_key == "a",
		"cancelling shortcut picker with Escape keeps user seated")

	# Selecting the current floor while seated closes the picker without standing up.
	root.push_input(_chord())
	root.push_input(_key(KEY_ENTER))
	check(not controls.picker.visible and controls.walk.seated and loader.binder.current_floor == 1,
		"picking the current floor while seated keeps user seated")

	# Focus loss while seated closes the shortcut picker without standing up.
	root.push_input(_chord())
	controls.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(not controls.picker.visible and controls.walk.seated and session.focused_agent_key == "a",
		"focus loss closes shortcut picker without leaving seated desk")
	controls.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)

	# Choosing another floor from a seated desk stands up at the lift and switches floors.
	root.push_input(_chord())
	_choose(true)
	check(not controls.picker.visible and not controls.walk.seated and loader.binder.current_floor == 2,
		"picking another floor stands up and switches floors")
	check(not _has_terminal_key(peer.frames), "navigation inside picker never leaks keys to PTY")
	_check_arrival("reduced motion, seated")

	# Opening from the lift panel still releases lift-panel focus on cancel or same-floor pick.
	controls._goal = controls._lift_panel
	controls._arrived()
	check(controls.picker.visible and controls.pointer.active == controls._lift_panel, "lift panel opens picker")
	root.push_input(_chord())
	check(not controls.picker.visible and controls.pointer.active == null,
		"Ctrl+Shift+F cancels lift-panel focus")
	controls._goal = controls._lift_panel
	controls._arrived()
	root.push_input(_key(KEY_ENTER))
	check(not controls.picker.visible and controls.pointer.active == null,
		"picking the current floor from lift panel releases focus")
	_unmount()


func test_floor_switch_lands_at_lift_entrance_facing_into_the_room() -> void:
	_mount()
	# Reduced motion: Ctrl+Shift+F commits and places the player at once.
	_wander()
	root.push_input(_chord())
	_choose(true)
	check(loader.binder.current_floor == 2 and not controls._ride.visible, "reduced motion switches at once")
	_check_arrival("reduced motion, Ctrl+Shift+F")

	# Reduced motion: the lift FLOORS panel, reached by walking to it.
	_wander()
	controls.walk.body.global_position = controls._lift_panel.approach
	controls._goal = controls._lift_panel
	controls._arrived()
	_choose(false)
	check(loader.binder.current_floor == 1, "lift panel switches back to floor 1")
	_check_arrival("reduced motion, lift panel")
	check(controls.pointer.active == null, "lift panel releases focus on arrival")

	# Normal motion: the pose holds until the doors are opaque, then lands on commit.
	session.reduced_motion = false
	for panel: bool in [false, true]:
		var label := "lift panel" if panel else "Ctrl+Shift+F"
		var floor_number := loader.binder.current_floor
		_wander()
		var before := _pose()
		if panel:
			controls._goal = controls._lift_panel
			controls._arrived()
		else:
			root.push_input(_chord())
		_choose(floor_number == 1)
		check(controls._ride.visible, label + ": doors start closing")
		_advance(0.2)
		check(_pose() == before and loader.binder.current_floor == floor_number, label + ": pose holds while doors close")
		_advance(0.25)
		check(controls._ride.visible and loader.binder.current_floor != floor_number, label + ": commit behind opaque doors")
		_check_arrival(label + " at commit")
		_advance(2.0)
		check(not controls._ride.visible, label + ": doors open")
		_check_arrival(label + " after doors open")
	_unmount()


func test_floor_readout_lights_at_contact_and_clears_with_the_doors() -> void:
	_mount()
	session.reduced_motion = false
	var ride := controls._ride
	var doors := ride.find_children("*", "ColorRect", true, false)[0] as ColorRect
	var metal := doors.material as ShaderMaterial
	var readout := doors.get_child(0) as Control
	for up: bool in [true, false]:
		root.push_input(_chord())
		_choose(up)
		controls.advance(.3)
		var approach: float = metal.get_shader_parameter("closed")
		check(approach < 1.0 and readout.modulate.a == 0.0,
			"no floor label suspended in the closing gap")
		# Stall on the return trip: the swap must still paint a fully latched frame.
		controls.advance(.1 if up else 3.0)
		check(ride.visible and is_same(metal.get_shader_parameter("closed"), 1.0) and readout.modulate.a == 1.0,
			"the destination lights on fully closed doors, even after a stall")
		if up:
			controls.advance(.36)
		check(is_same(metal.get_shader_parameter("closed"), 1.0), "hold through 0.76 s")
		controls.advance(.11)
		var release: float = metal.get_shader_parameter("closed")
		check(release > approach and release < 1.0 and readout.modulate.a == 0.0,
			"release gently without leaving the label over the new room")
		controls.advance(.33)
		check(not ride.visible, "clear the room by 1.20 s")
	_unmount()


func test_lift_dial_keeps_clear_of_captions_on_small_screens() -> void:
	_mount()
	var original := root.size
	root.size = Vector2i(641, 361)
	session.reduced_motion = false
	root.push_input(_chord())
	_choose(true)
	controls.advance(.4)
	var doors := controls._ride.find_children("*", "ColorRect", true, false)[0] as ColorRect
	var radius: float = (doors.material as ShaderMaterial).get_shader_parameter("radius")
	var center := (doors.get_child(0) as Control).get_global_rect().get_center()
	check(center.y >= radius and center.y + radius <= root.size.y - controls.feedback.caption_space(),
		"the whole dial fits above a full stack of arrival captions")
	root.size = original
	_unmount()


func test_floor_switch_from_a_seat_cancels_the_seat_return() -> void:
	_mount()
	session.reduced_motion = false
	_seat()
	_advance(1.0)
	var seat := controls.walk.eye.global_transform
	root.push_input(_chord())
	check(controls.picker.visible and controls.walk.seated, "picker opens seated")
	_choose(true)
	check(controls._ride.visible and not controls.walk.seated, "stands for the ride")
	check(not controls.walk.standing and controls.walk.eye.global_transform.is_equal_approx(seat),
		"the 0.6 s seat return starts from the seat")
	_advance(0.45)
	check(loader.binder.current_floor == 2, "committed behind opaque doors")
	_check_arrival("seated, at commit")
	# Every remaining frame of the ride and beyond the seat return keeps the arrival view.
	var drift := 0
	for _i in 120:
		controls.advance(STEP)
		if not controls.walk.eye.transform.is_equal_approx(Transform3D(Basis.IDENTITY, controls.walk.STAND)):
			drift += 1
	check(drift == 0 and not controls._ride.visible, "seat return never overrides the arrival view")
	_check_arrival("seated, after doors open")
	_unmount()


func test_floor_switch_while_walking_stops_and_lands_at_lift() -> void:
	_mount()
	session.reduced_motion = false
	for reduced: bool in [false, true]:
		var label := "walking, " + ("reduced" if reduced else "normal") + " motion"
		session.reduced_motion = reduced
		var floor_number := loader.binder.current_floor
		_wander()
		# Headless tests never tick the navigation map, so lay a straight route by hand.
		controls.walk._route = PackedVector3Array([Vector3(3.0, 0, 2.0)])
		controls.walk._velocity = Vector3.BACK * controls.walk.SPEED
		check(controls.walk.moving, label + ": walking")
		root.push_input(_chord())
		_choose(floor_number == 1)
		_advance(2.0)
		check(loader.binder.current_floor != floor_number, label + ": switched floors")
		_check_arrival(label)
	_unmount()


func test_cancelled_or_invalid_floor_rides_leave_the_pose_unchanged() -> void:
	_mount()
	for reason: String in ["same", "same reduced", "escape", "stale", "reassigned", "removed", "stale reduced"]:
		session.reduced_motion = reason.ends_with("reduced")
		if reason.begins_with("stale reduced"):
			session.mirror.needs_snapshot = true
		_wander()
		var before := _pose()
		root.push_input(_chord())
		_choose(not reason.begins_with("same"))
		_advance(0.2)
		match reason:
			"escape": root.push_input(_key(KEY_ESCAPE))
			"stale": session.mirror.needs_snapshot = true
			"reassigned":
				var roster := ROSTER.duplicate(true)
				roster.b.machineId = "m3"
				session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1,
					"machines":{"m1":{"name":"Sky", "drive":true}, "m3":{"name":"East", "drive":true}}, "agents":roster})
			"removed":
				var roster := ROSTER.duplicate(true)
				roster.erase("b")
				session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1,
					"machines":{"m1":{"name":"Sky", "drive":true}}, "agents":roster})
		_advance(2.0)
		check(loader.binder.current_floor == 1 and not controls._ride.visible, reason + ": stays on floor 1")
		check(_pose() == before, reason + ": pose unchanged")
		session.mirror.needs_snapshot = false
		_snapshot()
		controls.picker.close()
	_unmount()


func test_floor_switch_follows_the_world_arrival_anchor() -> void:
	_mount()
	# A world may turn and place its lift anywhere; arrival follows its anchor.
	var anchor := WorldContract.find_anchor(loader.world, "arrival")
	anchor.global_transform = Transform3D(Basis(Vector3.UP, PI / 2), Vector3(1.5, 0, 4.0))
	for reduced: bool in [true, false]:
		session.reduced_motion = reduced
		var floor_number := loader.binder.current_floor
		_wander()
		root.push_input(_chord())
		_choose(floor_number == 1)
		_advance(2.0)
		check(loader.binder.current_floor != floor_number, "switched floors")
		_check_arrival("turned anchor, " + ("reduced" if reduced else "normal") + " motion")
		check((-controls.walk.eye.global_basis.z).is_equal_approx(Vector3.LEFT), "faces the turned anchor's forward")
	_unmount()
