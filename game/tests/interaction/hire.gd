extends "res://tests/interaction/rooms.gd"

const PC := {"state":"connected", "freshness":"live", "drive":true}
const LEAD := {"key":"a", "machineId":"sky", "workspaceId":"garden", "agentKind":"pi",
	"paneId":"a", "terminalId":"a", "label":"Atlas", "freshness":"live"}
var loader := Loader.new()
var card := Card.new()


func _live() -> void:
	peer.receive({"v":1, "type":"world.snapshot", "rev":session.mirror.rev + 1,
		"machines":{"sky":PC}, "agents":roster.duplicate(true)})


func _run() -> void:
	session = root.get_node("Session") as SessionState
	peer.mirror = session.mirror
	peer.state = Peer.State.READY
	peer.host_state = "connected"
	session.link = peer
	root.add_child(loader)
	card.hide()
	root.add_child(card)
	loader.switch_to(&"meridian")
	var binder := loader.binder
	controls = Desktop.new()
	loader.world.add_child(controls)
	controls.setup(loader.world, loader.user, card, binder)
	controls.set_physics_process(false)
	roster.a = LEAD
	_live()
	for frame in 6:
		await physics_frame
		await process_frame
	_distance(240)
	_press(KEY_TAB, JOY_BUTTON_RIGHT_SHOULDER)
	assert(controls.pointer.current.key == "a")
	_press(KEY_TAB, JOY_BUTTON_RIGHT_SHOULDER)
	if controls.pointer.current.action != "Hire agent":
		push_error("Expected a vacant desk after the occupied targets")
		quit(1)
		return
	_cursor(true, "E · Hire agent")
	assert(peer.frames.is_empty())
	_press(KEY_E, JOY_BUTTON_A)
	assert(controls.walk.moving and peer.frames.is_empty())
	_live()
	_finish()
	_cursor(false)
	assert(peer.frames.size() == 1 and peer.frames[0].type == "hire.options" and peer.frames[0].v == 1)
	assert(not controls.walk.seated and session.focused_agent_key.is_empty())
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	_cursor(true, "E · Hire agent")
	assert(not card.visible and peer.frames.size() == 1)
	var eye := controls.walk.eye
	var screen := binder.stations[1].desk.get_node("monitor_surface") as Node3D
	_aim_at(screen)
	_cursor(true, "E · Hire agent")
	_click(eye.unproject_position(screen.global_position), MOUSE_BUTTON_LEFT)
	_finish()
	assert(peer.frames.size() == 2 and peer.frames[1].id != peer.frames[0].id)
	peer.receive({"v":1, "type":"link.state", "state":"reconnecting"})
	_cursor(true)
	assert(not card.visible and peer.frames.size() == 2)
	controls.free()
	await create_timer(.3).timeout
	print("Vacant desk → options only → cancel → click → link loss")
	quit()
