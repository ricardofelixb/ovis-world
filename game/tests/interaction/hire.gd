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
var locked_height := 0.0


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
	controls._aim = null
	for i in controls.pointer.targets.size():
		_tab()
		assert(controls.pointer.current == null or controls.pointer.current.action != "Hire agent",
			"Tab skips empty hirable desks")
	controls.pointer.select(null)
	controls._aim = null
	var desk := loader.binder.stations[number - 1].desk
	var vacancy: Desktop.Target = controls._vacancies.get(number)
	assert(vacancy != null and vacancy.action == "Hire agent")
	controls.walk.body.global_position = vacancy.approach
	controls.walk.eye.look_at(desk.to_global(Vector3(0, .8, 0)))
	controls.advance(0.016)
	assert(controls._action_target() == vacancy)
	_press(KEY_ENTER, JOY_BUTTON_A)
	_finish()
	assert(controls.hire.visible and peer.frames[-1].type == "hire.options")


# Closing a modal restarts the gaze dwell before the banner returns.
func _reroam(prompt: String) -> void:
	_cursor(true)
	_dwell()
	_cursor(true, prompt)


func _shows(text: String) -> bool:
	for label: Label in controls.hire.find_children("*", "Label", true, false):
		if label.is_visible_in_tree() and text in label.text:
			return true
	return false


func _shows_exactly(text: String) -> bool:
	for label: Label in controls.hire.find_children("*", "Label", true, false):
		if label.is_visible_in_tree() and label.text == text:
			return true
	return false


# Space left between the assignment field and the status line.
func _slack() -> float:
	var task := _find_edit("What should the agent do first?")
	for label: Label in controls.hire.find_children("*", "Label", true, false):
		if label.text.begins_with("The assignment may"):
			return label.get_global_rect().position.y - task.get_global_rect().end.y
	return INF


func _panel() -> PanelContainer:
	return controls.hire.find_children("*", "PanelContainer", true, false)[0]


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
	await _new_workspace_empty_desk()
	await _new_workspace_from_floor_directory()
	await _authority()
	controls.free()
	await create_timer(.3).timeout
	print("Vacancy routes, keyboard and mouse hire, cancel, stale, timeouts and receipts passed")
	quit()


func _approach() -> void:
	_tab()
	assert(controls.pointer.current.key == "a")
	_tab()
	assert(controls.pointer.current.key == "a", "Tab skips empty hirable desks")
	controls.pointer.select(null)
	controls._aim = null
	var vacancy: Desktop.Target = controls._vacancies.get(2)
	assert(vacancy != null and vacancy.action == "Hire agent")
	var screen := loader.binder.stations[1].desk.get_node("monitor_surface") as Node3D
	controls.walk.body.global_position = vacancy.approach + Vector3(0, 0, 1.0)
	_aim_at(screen)
	_cursor(true)
	_dwell()
	_cursor(true, "E · Hire agent")
	# Another vacant desk with the same label restarts the dwell.
	var neighbor := loader.binder.stations[2].desk.get_node("monitor_surface") as Node3D
	_aim_at(neighbor)
	assert(controls._action_target() == controls._vacancies.get(3))
	_cursor(true)
	_aim_at(screen)
	assert(controls._action_target() == vacancy)
	_cursor(true)
	assert(peer.frames.is_empty())
	_press(KEY_ENTER, JOY_BUTTON_A) # Enter acts before the banner appears.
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
	_reroam("E · Hire agent")
	assert(not card.visible and peer.frames.size() == 1)
	var eye := controls.walk.eye
	_aim_at(screen)
	_cursor(true, "E · Hire agent")
	_click(eye.unproject_position(screen.global_position), MOUSE_BUTTON_LEFT)
	assert(controls.walk.moving and not controls._fade.visible, "click walks to vacant desk")
	_finish()
	assert(peer.frames.size() == 2 and peer.frames[1].id != peer.frames[0].id)
	peer.receive({"v":1, "type":"link.state", "state":"reconnecting"})
	_cursor(true)
	assert(not card.visible and peer.frames.size() == 2)
	peer.receive({"v":1, "type":"link.state", "state":"connected"})


func _project() -> void:
	_press(KEY_E, JOY_BUTTON_A)
	assert(controls._fade.visible and not controls.walk.moving, "gazed E quick-travels to vacant desk")
	_finish()
	var options: Dictionary = peer.frames[-1]
	_catalog(str(peer.frames[1].id))
	assert(not root.gui_get_focus_owner() is OptionButton)
	_catalog(str(options.id))
	await process_frame
	var choices := controls.hire.find_children("*", "OptionButton", true, false)
	assert(choices.size() == 2, "machine name is read-only, not a selector")
	var workspace := choices[0] as OptionButton
	assert(workspace.text == "Garden" and not workspace.is_visible_in_tree(), "locked workspace is context, not a field")
	assert(_shows_exactly("Sky · Garden") and not _shows("Machine") and not _shows("Workspace"))
	var harness := choices[1] as OptionButton
	assert(harness.selected == 0 and harness.has_focus(), "focus harness without selecting it")
	locked_height = _panel().size.y
	assert(_slack() < 36 and root.get_visible_rect().encloses(_find_button("Hire").get_global_rect()), "locked card fits its fields")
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
	assert(not controls.hire.visible and not card.visible, "confirming hire closes modal immediately")
	_reroam("E · Hire agent")
	assert(_shows("Starting the agent…"), "starting notice shows via top banner")
	_press(KEY_ENTER, JOY_BUTTON_A)
	_finish()
	assert(peer.frames.size() == 4 and not controls.hire.visible, "single-flight blocks second hire while sending")
	assert(_shows("Waiting for confirmation of your previous hire."))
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
	assert(not controls.hire.visible and _shows("held"), "show the outcome via notice even after the desk fills")


func _empty_room() -> void:
	_open_desk(8)
	assert(not _shows("Sky"), "loading clears the previous subtitle")
	_catalog(str(peer.frames[-1].id))
	await process_frame
	var selectors := controls.hire.find_children("*", "OptionButton", true, false)
	assert(selectors.size() == 2 and _shows_exactly("Sky") and not _shows("West") and not _shows("Machine"))
	assert(_shows_exactly("Workspace") and _panel().size.y > locked_height and _slack() < 36, "open room keeps its picker")
	var workspace := selectors[0] as OptionButton
	var harness := selectors[1] as OptionButton
	var hire: Button
	for button: Button in controls.hire.find_children("*", "Button", true, false):
		if button.text == "Hire":
			hire = button
	assert(workspace.has_focus() and not workspace.disabled and not harness.disabled)
	assert(workspace.item_count == 4 and harness.item_count == 3, "open sky choices plus New workspace")
	assert(workspace.get_item_text(1) == "Workshop" and workspace.get_item_text(2) == "Garden" and "New workspace" in workspace.get_item_text(3))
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
	# Clicking Cancel before confirmation closes the card, restores roam and sends nothing.
	var cancel := _find_button("Cancel")
	assert(cancel != null)
	_click(cancel.get_global_rect().get_center(), MOUSE_BUTTON_LEFT)
	assert(not controls.hire.visible and not card.visible and peer.frames[-1].type == "hire.options")
	_reroam("E · Hire agent")
	_open_desk(8)
	_catalog(str(peer.frames[-1].id))
	await process_frame
	_pick(1)
	_tab()
	_pick(1)
	await process_frame
	_click(hire.get_global_rect().get_center(), MOUSE_BUTTON_LEFT)
	var create := peer.frames[-1]
	assert(create.type == "hire.create" and create.machine_id == "sky" and create.workspace_id == "lab" and create.kind == "pi" and not create.has("first_message"))
	assert(not controls.hire.visible and not card.visible, "mouse hire closes modal immediately")
	_reroam("E · Hire agent")
	assert(_shows("Starting the agent…"))
	_press(KEY_E, JOY_BUTTON_A)
	_finish()
	assert(peer.frames[-1] == create and not controls.hire.visible, "only one in flight while sending")
	assert(_shows("Waiting for confirmation of your previous hire."))
	peer.receive({"v":1, "type":"hire.result", "status":"started", "id":create.id, "machine_id":"sky",
		"workspace_id":"lab", "kind":"pi", "pane_id":"lab-pane"})
	assert(not controls.hire.visible and _shows("Agent started."))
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
	assert(not controls.hire.visible and not card.visible and _shows("in time"))
	_reroam("E · Hire agent")
	for outcome: String in ["failed", "wrong pane", "wrong owner", "timeout", "disconnect", "queued", "sent"]:
		_open_desk(4)
		_catalog(str(peer.frames[-1].id))
		_pick(1)
		_tab()
		(root.gui_get_focus_owner() as LineEdit).insert_text_at_caret("Review")
		_tab()
		_press(KEY_ENTER, JOY_BUTTON_A)
		assert(not controls.hire.visible and not card.visible and _shows("Starting the agent…"))
		assert(timeout.time_left > 60.0, "leave time for readiness before waiting for the receipt")
		var result := {"v":1, "type":"hire.result", "status":"started", "id":peer.frames[-1].id,
			"machine_id":"sky", "workspace_id":"garden", "kind":"pi", "pane_id":"new", "message_state":"queued"}
		match outcome:
			"failed": result.status = "failed"
			"sent": result.message_state = "sent"
			"wrong pane": result.pane_id = ""
			"wrong owner": result.machine_id = "west"
			"timeout": timeout.timeout.emit()
			"disconnect":
				peer.state = Peer.State.RECONNECTING
				peer.state = Peer.State.READY
		peer.receive(result)
		assert(not controls.hire.visible and not card.visible)
		assert(_shows(outcome if outcome in ["failed", "queued", "sent"] else "unknown"))


func _find_button(text: String) -> Button:
	for button: Button in controls.hire.find_children("*", "Button", true, false):
		if button.text == text:
			return button
	return null


func _find_edit(placeholder: String) -> LineEdit:
	for edit: LineEdit in controls.hire.find_children("*", "LineEdit", true, false):
		if edit.placeholder_text == placeholder:
			return edit
	return null


func _new_workspace_empty_desk() -> void:
	# An empty room can still create a new workspace even when Ovis has 0 open workspaces.
	roster = {"a":LEAD}
	_live()
	_open_desk(8)
	var empty_ws_catalog := [{"id":"sky", "name":"Sky", "workspaces":[],
		"agents":[{"kind":"pi", "label":"Pi"}, {"kind":"codex", "label":"Codex"}]}]
	peer.receive({"v":1, "type":"hire.catalog", "id":peer.frames[-1].id, "machines":empty_ws_catalog})
	await process_frame
	var selectors := controls.hire.find_children("*", "OptionButton", true, false)
	var workspace := selectors[0] as OptionButton
	var harness := selectors[1] as OptionButton
	assert(workspace.item_count == 2 and "New workspace" in workspace.get_item_text(1) and workspace.has_focus())
	_press(KEY_ESCAPE, JOY_BUTTON_B)

	_open_desk(8)
	_catalog(str(peer.frames[-1].id))
	await process_frame
	workspace.select(3)
	workspace.item_selected.emit(3)
	await process_frame
	var dirs_req: Dictionary = peer.frames[-1]
	assert(dirs_req.type == "hire.directories" and dirs_req.machine_id == "sky" and not dirs_req.has("path"))
	peer.receive({"v":1, "type":"hire.directory_list", "id":dirs_req.id, "path":"/home/sky",
		"parent":"/home", "home":"/home/sky", "directories":["notes", "projects"], "truncated":false})
	await process_frame
	var list := controls.hire.find_children("*", "ItemList", true, false)[0] as ItemList
	var path_edit := _find_edit("/path/to/folder")
	var filter_edit := _find_edit("Filter folders…")
	assert(_find_edit("Defaults to folder name") == null, "the folder names the workspace")
	var up_btn := _find_button("↑")
	var home_btn := _find_button("~")
	var hire_btn := _find_button("Hire")
	assert(path_edit.text == "/home/sky" and list.item_count == 2 and not up_btn.disabled and home_btn.disabled)
	assert(hire_btn.disabled, "harness not yet chosen")
	# Filter narrows visible folders without sending requests.
	filter_edit.text = "pro"
	filter_edit.text_changed.emit("pro")
	assert(list.item_count == 1 and list.get_item_text(0) == "projects")
	# Activating a folder navigates into it.
	list.item_activated.emit(0)
	var sub_req: Dictionary = peer.frames[-1]
	assert(sub_req.type == "hire.directories" and sub_req.path == "/home/sky/projects")
	peer.receive({"v":1, "type":"hire.directory_list", "id":sub_req.id, "path":"/home/sky/projects",
		"parent":"/home/sky", "home":"/home/sky", "directories":["app"], "truncated":false})
	await process_frame
	assert(path_edit.text == "/home/sky/projects" and not home_btn.disabled and list.item_count == 1)
	# Up navigates back to parent.
	up_btn.pressed.emit()
	assert(peer.frames[-1].type == "hire.directories" and peer.frames[-1].path == "/home/sky")
	peer.receive({"v":1, "type":"hire.directory_list", "id":peer.frames[-1].id, "path":"/home/sky",
		"parent":"/home", "home":"/home/sky", "directories":["notes", "projects"], "truncated":false})
	path_edit.text = "/not-readable"
	path_edit.text_submitted.emit(path_edit.text)
	peer.receive({"v":1, "type":"hire.directory_list", "id":peer.frames[-1].id, "error":"not_found"})
	assert(path_edit.text == "/home/sky" and list.item_count == 2 and _shows("Could not open folder."))
	# Typing a path and pressing Enter browses that path.
	path_edit.text = "/home/sky/projects/app"
	path_edit.text_submitted.emit("/home/sky/projects/app")
	assert(peer.frames[-1].type == "hire.directories" and peer.frames[-1].path == "/home/sky/projects/app")
	peer.receive({"v":1, "type":"hire.directory_list", "id":peer.frames[-1].id, "path":"/home/sky/projects/app",
		"parent":"/home/sky/projects", "home":"/home/sky", "directories":[], "truncated":false})
	await process_frame
	harness.select(2)
	harness.item_selected.emit(2)
	assert(not hire_btn.disabled)
	hire_btn.pressed.emit()
	var create_ws: Dictionary = peer.frames[-1]
	assert(create_ws.type == "hire.create_workspace" and create_ws.machine_id == "sky"
		and create_ws.cwd == "/home/sky/projects/app" and not create_ws.has("label") and create_ws.kind == "codex")
	assert(not controls.hire.visible and not card.visible, "new-workspace desk hire closes modal immediately")
	_reroam("E · Hire agent")
	assert(_shows("Starting the agent…"))
	controls.hire.open_new_workspace("sky")
	assert(peer.frames[-1] == create_ws and not controls.hire.visible and _shows("Waiting for confirmation of your previous hire."))
	peer.receive({"v":1, "type":"hire.result", "id":create_ws.id, "status":"started",
		"machine_id":"sky", "workspace_id":"ws-app", "pane_id":"pane-app", "kind":"codex"})
	assert(not controls.hire.visible and _shows("Agent started."))
	roster["app"] = LEAD.merged({"key":"app", "workspaceId":"ws-app", "workspaceLabel":"App",
		"agentKind":"codex", "paneId":"pane-app", "terminalId":"term-app"}, true)
	_live()
	assert(loader.binder.stations[7].key == "app", "empty-desk new workspace honors desk 8 via place_hire")


func _new_workspace_from_floor_directory() -> void:
	# Fill all 12 desks (3 rooms) on sky's floor 1.
	roster.clear()
	for i in 12:
		var k := "full%02d" % i
		roster[k] = LEAD.merged({"key":k, "workspaceId":"w%d" % (i / 4), "workspaceLabel":"Room %d" % (i / 4),
			"paneId":k, "terminalId":k}, true)
	_live({"sky":PC, "west":PC.merged({"drive":false}, true)})
	for d in range(1, 13):
		assert(loader.binder.vacancy(1, d).is_empty(), "all 12 desks on floor 1 are occupied")
	# Open floor directory and launch New workspace via shortcut N on full drive floor.
	controls.picker.open(loader.binder.current_floor, loader.binder.floors, true)
	assert(controls.picker.visible and loader.binder.floors[0].can_drive)
	_press(KEY_N, JOY_BUTTON_X)
	assert(not controls.picker.visible and controls.hire.visible)
	assert(peer.frames[-1].type == "hire.options")
	_catalog(str(peer.frames[-1].id))
	await process_frame
	# Direct New workspace mode immediately requests directories.
	var dir_req: Dictionary = peer.frames[-1]
	assert(dir_req.type == "hire.directories" and dir_req.machine_id == "sky")
	assert(_find_edit("/path/to/folder").has_focus() and _shows_exactly("Sky"))
	peer.receive({"v":1, "type":"hire.directory_list", "id":dir_req.id, "path":"/srv/overflow",
		"parent":"/srv", "home":"/home/sky", "directories":[], "truncated":false})
	await process_frame
	var selectors := controls.hire.find_children("*", "OptionButton", true, false)
	var harness := selectors[1] as OptionButton
	harness.select(1)
	harness.item_selected.emit(1)
	_find_button("Hire").pressed.emit()
	var create_ws: Dictionary = peer.frames[-1]
	assert(create_ws.type == "hire.create_workspace" and create_ws.machine_id == "sky"
		and create_ws.cwd == "/srv/overflow" and create_ws.kind == "pi" and not create_ws.has("label"))
	assert(not controls.hire.visible and not card.visible, "directory new-workspace hire closes modal immediately")
	_reroam("")
	assert(controls._action_target().action == "Atlas")
	assert(_shows("Starting the agent…"))
	peer.receive({"v":1, "type":"hire.result", "id":create_ws.id, "status":"started",
		"machine_id":"sky", "workspace_id":"ws-overflow", "pane_id":"pane-ov", "kind":"pi"})
	assert(not controls.hire.visible and _shows("Agent started."))
	assert(loader.binder._hire == null or loader.binder._hire.pane != "pane-ov", "directory-opened new workspace uses normal seating, not place_hire")
	roster["ov"] = LEAD.merged({"key":"ov", "workspaceId":"ws-overflow", "workspaceLabel":"Overflow",
		"agentKind":"pi", "paneId":"pane-ov", "terminalId":"term-ov"}, true)
	_live({"sky":PC, "west":PC.merged({"drive":false}, true)})
	var place := loader.binder.seating.location("ov")
	assert(place.x >= 2 and loader.binder.seating.floor_machine(place.x) == "sky", "new workspace seats on overflow floor")
	# Losing drive access closes directory-opened hire card cleanly.
	controls.hire.open_new_workspace("sky")
	_catalog(str(peer.frames[-1].id))
	await process_frame
	_live({"sky":PC.merged({"drive":false}, true)})
	assert(not controls.hire.visible, "lost drive closes directory-opened new workspace dialog")
	# Restore clean roster for _authority().
	roster = {"a":LEAD}
	_live()


func _authority() -> void:
	_open_desk(12)
	peer.receive({"v":1, "type":"hire.catalog", "id":peer.frames[-1].id, "machines":[OTHER]})
	assert(not controls.hire.visible and not card.visible and _shows("No agents") and not root.gui_get_focus_owner() is OptionButton, "no fallback to west")
	_reroam("E · Hire agent")
	_open_desk(12)
	peer.receive({"v":1, "type":"hire.catalog", "id":peer.frames[-1].id, "error":"denied"})
	assert(not controls.hire.visible and not card.visible and _shows("denied"))
	_reroam("E · Hire agent")
	_open_desk(12)
	var unsafe: Dictionary = CATALOG[1].duplicate(true)
	unsafe.name = "private/path"
	peer.receive({"v":1, "type":"hire.catalog", "id":peer.frames[-1].id, "machines":[unsafe]})
	assert(not _shows("private/path"))
	var width := _panel().size.x
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	_open_desk(12)
	unsafe.name = "Sky" + "y".repeat(300)
	peer.receive({"v":1, "type":"hire.catalog", "id":peer.frames[-1].id, "machines":[unsafe]})
	await process_frame
	assert(_panel().size.x == width and _panel().get_global_rect().encloses(_find_button("Cancel").get_global_rect()), "long names ellipsize")
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	assert(not controls.hire.visible and not card.visible)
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
