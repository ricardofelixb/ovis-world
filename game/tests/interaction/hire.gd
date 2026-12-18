extends "res://tests/interaction/rooms.gd"

const PC := {"state":"connected", "freshness":"live", "drive":true}
const LEAD := {"key":"a", "machineId":"sky", "workspaceId":"garden", "agentKind":"pi",
	"paneId":"a", "terminalId":"a", "label":"Atlas", "freshness":"live"}
const CATALOG := [{"id":"sky", "name":"Sky", "workspaces":[{"id":"lab", "name":"Workshop"},
	{"id":"garden", "name":"Garden"}], "agents":[{"kind":"pi", "label":"Pi"}, {"kind":"codex", "label":"Codex"}]}]
var loader := Loader.new()
var card := Card.new()


func _live() -> void:
	peer.receive({"v":1, "type":"world.snapshot", "rev":session.mirror.rev + 1,
		"machines":{"sky":PC}, "agents":roster.duplicate(true)})


func _catalog(id: String) -> void:
	peer.receive({"v":1, "type":"hire.catalog", "id":id, "machines":CATALOG})


func _pick(index: int) -> void:
	var selector := root.gui_get_focus_owner() as OptionButton
	assert(selector and not selector.disabled)
	selector.select(index)
	selector.item_selected.emit(index)


func _tab() -> void:
	_press(KEY_TAB, JOY_BUTTON_RIGHT_SHOULDER)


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
	_press(KEY_ENTER, JOY_BUTTON_A)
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
	peer.receive({"v":1, "type":"link.state", "state":"connected"})
	_press(KEY_E, JOY_BUTTON_A)
	_finish()
	var options: Dictionary = peer.frames[-1]
	_catalog(str(peer.frames[1].id))
	assert(not root.gui_get_focus_owner() is OptionButton)
	_catalog(str(options.id))
	await process_frame
	var choices := controls.hire.find_children("*", "OptionButton", true, false)
	if choices.size() != 3:
		push_error("Expected machine, workspace and harness choices")
		quit(1)
		return
	var machine := choices[0] as OptionButton
	var workspace := choices[1] as OptionButton
	assert(machine.disabled and machine.text == "Sky" and workspace.disabled and workspace.text == "Garden")
	var harness := choices[2] as OptionButton
	if harness.selected != 0:
		push_error("Opening a project must not implicitly choose a harness")
		quit(1)
		return
	_press(KEY_ENTER, JOY_BUTTON_A)
	assert(harness.get_popup().visible and controls.hire.visible)
	_press(KEY_DOWN, JOY_BUTTON_DPAD_DOWN)
	_press(KEY_ENTER, JOY_BUTTON_A)
	await process_frame
	assert(harness.text == "Codex")
	_tab()
	var task := root.gui_get_focus_owner() as LineEdit
	assert(task)
	var key := InputEventKey.new()
	key.keycode = KEY_E
	key.unicode = 101
	key.pressed = true
	root.push_input(key)
	key.pressed = false
	root.push_input(key)
	_press(KEY_ENTER, JOY_BUTTON_A)
	_press(KEY_F7, JOY_BUTTON_A)
	_press(KEY_F11, JOY_BUTTON_A)
	var position := loader.user.position
	_hold(KEY_W, JOY_AXIS_LEFT_Y, 12)
	assert(loader.user.position == position, "polled movement is paused while typing")
	assert(task.text == "e" and controls.hire.visible and not card.visible and not controls.walk.moving)
	assert(peer.frames.size() == 3 and not controls.terminal.mic.recording)
	_tab()
	assert((root.gui_get_focus_owner() as Button).text == "Hire")
	_press(KEY_ENTER, JOY_BUTTON_A)
	var create: Dictionary = peer.frames[-1]
	assert(create.id != options.id and create == {"v":1, "type":"hire.create", "id":create.id,
		"machine_id":"sky", "workspace_id":"garden", "kind":"codex", "first_message":"e"})
	_press(KEY_ENTER, JOY_BUTTON_A)
	assert(peer.frames.size() == 4)
	var receipt := {"v":1, "type":"hire.result", "id":options.id, "status":"started",
		"machine_id":"sky", "workspace_id":"garden", "kind":"codex", "pane_id":"p", "message_state":"held"}
	peer.receive(receipt)
	assert(session.mirror.agents.size() == 1)
	# The roster can fill the requested seat before the receipt arrives.
	roster.b = LEAD.merged({"key":"b", "agentKind":"codex", "paneId":"p", "terminalId":"p"}, true)
	_live()
	receipt.id = create.id
	peer.receive(receipt)
	assert(binder.stations[1].key == "b" and peer.frames.size() == 4 and session.focused_agent_key.is_empty())
	var held := false
	for label: Label in controls.hire.find_children("*", "Label", true, false):
		held = held or (label.is_visible_in_tree() and "held" in label.text)
	assert(held, "Show the confirmed start and held assignment even after the desk fills")
	controls.free()
	await create_timer(.3).timeout
	print("Vacant desk → options only → cancel → click → link loss")
	quit()
