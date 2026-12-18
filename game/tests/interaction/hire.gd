extends "res://tests/interaction/rooms.gd"

const PC := {"state":"connected", "freshness":"live", "drive":true}
const LEAD := {"key":"a", "machineId":"sky", "workspaceId":"garden", "agentKind":"pi",
	"paneId":"a", "terminalId":"a", "label":"Atlas", "freshness":"live"}
const OTHER := {"id":"west", "name":"West", "workspaces":[{"id":"west-only", "name":"Other"}],
	"agents":[{"kind":"other", "label":"Other"}]}
const CATALOG := [OTHER, {"id":"sky", "name":"Sky", "workspaces":[{"id":"lab", "name":"Workshop"},
	{"id":"garden", "name":"Garden"}], "agents":[{"kind":"pi", "label":"Pi"}, {"kind":"codex", "label":"Codex"}]}]
var loader := Loader.new()
var card := Card.new()


func _live(machines := {"sky":PC, "west":PC}) -> void:
	peer.receive({"v":1, "type":"world.snapshot", "rev":session.mirror.rev + 1,
		"machines":machines, "agents":roster.duplicate(true)})


func _catalog(id: String) -> void:
	peer.receive({"v":1, "type":"hire.catalog", "id":id, "machines":CATALOG})


func _pick(index: int) -> void:
	var selector := root.gui_get_focus_owner() as OptionButton
	assert(selector and not selector.disabled)
	selector.select(index)
	selector.item_selected.emit(index)


func _tab() -> void:
	_press(KEY_TAB, JOY_BUTTON_RIGHT_SHOULDER)


func _open_desk(number: int) -> void:
	controls.pointer.select(null)
	for i in controls.pointer.targets.size():
		_tab()
		if controls.pointer.current.desk == loader.binder.stations[number - 1].desk:
			break
	assert(controls.pointer.current.action == "Hire agent")
	_press(KEY_ENTER, JOY_BUTTON_A)
	_finish()
	assert(controls.hire.visible and peer.frames[-1].type == "hire.options")


func _shows(text: String) -> bool:
	for label: Label in controls.hire.find_children("*", "Label", true, false):
		if label.is_visible_in_tree() and text in label.text:
			return true
	return false


func _run() -> void:
	root.size = Vector2i(1152, 648)
	session = root.get_node("Session") as SessionState
	peer.mirror = session.mirror
	peer.state = Peer.State.READY
	peer.host_state = "connected"
	session.link = peer
	root.add_child(loader)
	card.hide()
	root.add_child(card)
	loader.switch_to(&"meridian")
	controls = Desktop.new()
	loader.world.add_child(controls)
	controls.setup(loader.world, loader.user, card, loader.binder)
	controls.set_physics_process(false)
	roster.a = LEAD
	_live()
	for frame in 6:
		await physics_frame
		await process_frame
	_distance(240)
	await _approach()
	await _project()
	await _empty_room()
	_authority()
	controls.free()
	await create_timer(.3).timeout
	print("Vacancy routes, keyboard and mouse hire, cancel, stale, timeouts and receipts passed")
	quit()


func _approach() -> void:
	_tab()
	assert(controls.pointer.current.key == "a")
	_tab()
	assert(controls.pointer.current.action == "Hire agent")
	_cursor(true, "E · Hire agent")
	assert(peer.frames.is_empty())
	_press(KEY_ENTER, JOY_BUTTON_A)
	assert(controls.walk.moving and peer.frames.is_empty())
	_live()
	_finish()
	_cursor(false)
	await process_frame
	await process_frame
	var cancel := root.gui_get_focus_owner() as Button
	assert(cancel.text == "Cancel" and root.get_visible_rect().encloses(cancel.get_global_rect()), "loading card fits the window")
	assert(peer.frames.size() == 1 and peer.frames[0].type == "hire.options" and peer.frames[0].v == 1)
	assert(not controls.walk.seated and session.focused_agent_key.is_empty())
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	_cursor(true, "E · Hire agent")
	assert(not card.visible and peer.frames.size() == 1)
	var eye := controls.walk.eye
	var screen := loader.binder.stations[1].desk.get_node("monitor_surface") as Node3D
	_aim_at(screen)
	_cursor(true, "E · Hire agent")
	_click(eye.unproject_position(screen.global_position), MOUSE_BUTTON_LEFT)
	_finish()
	assert(peer.frames.size() == 2 and peer.frames[1].id != peer.frames[0].id)
	peer.receive({"v":1, "type":"link.state", "state":"reconnecting"})
	_cursor(true)
	assert(not card.visible and peer.frames.size() == 2)
	peer.receive({"v":1, "type":"link.state", "state":"connected"})


func _project() -> void:
	_press(KEY_E, JOY_BUTTON_A)
	_finish()
	var options: Dictionary = peer.frames[-1]
	_catalog(str(peer.frames[1].id))
	assert(not root.gui_get_focus_owner() is OptionButton)
	_catalog(str(options.id))
	await process_frame
	var choices := controls.hire.find_children("*", "OptionButton", true, false)
	assert(choices.size() == 2, "machine name is read-only, not a selector")
	var workspace := choices[0] as OptionButton
	assert(_shows("Sky") and workspace.disabled and workspace.text == "Garden")
	var harness := choices[1] as OptionButton
	assert(harness.selected == 0 and harness.has_focus(), "focus harness without selecting it")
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
	var hire := root.gui_get_focus_owner() as Button
	assert(hire.text == "Hire")
	key.ctrl_pressed = true
	key.shift_pressed = true
	key.keycode = KEY_SPACE
	key.unicode = 32
	for down: bool in [true, false]:
		key.pressed = down
		root.push_input(key)
	assert(peer.frames.size() == 3 and not controls.terminal.mic.recording, "voice shortcut cannot confirm")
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
	assert(loader.binder.stations[1].key == "b" and peer.frames.size() == 4 and session.focused_agent_key.is_empty())
	assert(_shows("held"), "show the outcome even after the desk fills")


func _empty_room() -> void:
	_open_desk(8)
	_catalog(str(peer.frames[-1].id))
	await process_frame
	var selectors := controls.hire.find_children("*", "OptionButton", true, false)
	assert(selectors.size() == 2 and _shows("Sky") and not _shows("West"))
	var workspace := selectors[0] as OptionButton
	var harness := selectors[1] as OptionButton
	var hire: Button
	for button: Button in controls.hire.find_children("*", "Button", true, false):
		if button.text == "Hire":
			hire = button
	assert(workspace.has_focus() and not workspace.disabled and not harness.disabled)
	assert(workspace.item_count == 3 and harness.item_count == 3, "only sky choices")
	assert(workspace.selected == 0 and harness.selected == 0 and hire.disabled)
	_pick(1)
	_tab()
	_pick(1)
	_tab()
	var task := root.gui_get_focus_owner() as LineEdit
	assert(task.text == "" and not hire.disabled)
	task.insert_text_at_caret("x\u007f")
	await process_frame
	_click(hire.get_global_rect().get_center(), MOUSE_BUTTON_LEFT)
	assert(hire.disabled and peer.frames[-1].type == "hire.options", "reject control characters before sending")
	task.clear()
	task.text_changed.emit(task.text)
	await process_frame
	_click(hire.get_global_rect().get_center(), MOUSE_BUTTON_LEFT)
	var create := peer.frames[-1]
	assert(create.type == "hire.create" and create.machine_id == "sky" and create.workspace_id == "lab" and create.kind == "pi" and not create.has("first_message"))
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	_press(KEY_E, JOY_BUTTON_A)
	_finish()
	assert(peer.frames[-1] == create and not controls.hire.visible, "only one in flight after dismissal")
	peer.receive({"v":1, "type":"hire.result", "status":"started", "id":create.id, "machine_id":"sky",
		"workspace_id":"lab", "kind":"pi", "pane_id":"lab-pane"})
	roster.c = LEAD.merged({"key":"c", "workspaceId":"lab", "paneId":"lab-pane", "terminalId":"c"}, true)
	_live()
	assert(loader.binder.stations[7].key == "c", "receipt before discovery honors desk 8")
	_open_desk(3)
	_catalog(str(peer.frames[-1].id))
	_pick(1)
	roster.d = LEAD.merged({"key":"d", "paneId":"other", "terminalId":"d"}, true)
	_live()
	assert(not controls.hire.visible and not card.visible and peer.frames[-1].type == "hire.options")
	_open_desk(4)
	var timeout := controls.hire.find_children("*", "Timer", false, false)[0] as Timer
	timeout.timeout.emit()
	_catalog(str(peer.frames[-1].id))
	assert(_shows("in time") and not hire.is_visible_in_tree())
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	for outcome: String in ["failed", "wrong pane", "wrong owner", "timeout", "queued"]:
		_open_desk(4)
		_catalog(str(peer.frames[-1].id))
		_pick(1)
		_tab()
		(root.gui_get_focus_owner() as LineEdit).insert_text_at_caret("Review")
		_tab()
		_press(KEY_ENTER, JOY_BUTTON_A)
		var result := {"v":1, "type":"hire.result", "status":"started", "id":peer.frames[-1].id,
			"machine_id":"sky", "workspace_id":"garden", "kind":"pi", "pane_id":"new", "message_state":"queued"}
		match outcome:
			"failed": result.status = "failed"
			"wrong pane": result.pane_id = ""
			"wrong owner": result.machine_id = "west"
			"timeout": timeout.timeout.emit()
		peer.receive(result)
		assert(_shows(outcome if outcome in ["failed", "queued"] else "unknown"))
		_press(KEY_ESCAPE, JOY_BUTTON_B)


func _authority() -> void:
	_open_desk(12)
	peer.receive({"v":1, "type":"hire.catalog", "id":peer.frames[-1].id, "machines":[OTHER]})
	assert(_shows("No agents") and not root.gui_get_focus_owner() is OptionButton, "no fallback to west")
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	_open_desk(12)
	var unsafe: Dictionary = CATALOG[1].duplicate(true)
	unsafe.name = "private/path"
	peer.receive({"v":1, "type":"hire.catalog", "id":peer.frames[-1].id, "machines":[unsafe]})
	assert(not _shows("private/path"))
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	for stage: String in ["catalog", "submit", "open"]:
		_open_desk(12)
		var options := peer.frames[-1]
		if stage == "catalog":
			session.mirror.machines.erase("sky")
			_catalog(str(options.id))
		else:
			_catalog(str(options.id))
			_pick(1)
			_tab()
			_pick(1)
			_tab()
			_tab()
			if stage == "submit":
				session.mirror.machines.sky = PC.merged({"freshness":"stale"}, true)
				_press(KEY_ENTER, JOY_BUTTON_A)
			else:
				_live({"west":PC})
		assert(not controls.hire.visible and peer.frames[-1] == options, "revoked at " + stage)
		_live()
	roster.clear()
	_live({"sky":PC})
	_open_desk(12)
	_catalog(str(peer.frames[-1].id))
	_live({"replacement":PC})
	assert(loader.binder.seating.floor_machine(1) == "replacement" and not controls.hire.visible, "floor changed under dialog")
