extends "res://tests/interaction/desktop_case.gd"


func _key(root: Window, code: Key, ctrl := false, shift := false) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	if code == KEY_B:
		event.unicode = 98
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	event.pressed = true
	root.push_input(event)


func test_notebook_routing_and_edit_isolation() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var session := root.get_node("Session") as SessionState
	var saved := session.link
	var reduced := session.reduced_motion
	session.reduced_motion = true
	var peer := Peer.new()
	peer.mirror = session.mirror
	peer.state = Peer.State.READY
	peer.host_state = "connected"
	session.link = peer
	var loader := Loader.new()
	root.add_child(loader)
	var card := Card.new()
	card.hide()
	root.add_child(card)
	loader.switch_to(&"meridian")
	controls = Desktop.new()
	loader.world.add_child(controls)
	controls.setup(loader.world, loader.user, card, loader.binder)
	controls.set_physics_process(false)
	session.mirror.apply({"type":"world.snapshot", "rev":1,
		"machines":{"m":{"name":"Sky", "state":"connected", "freshness":"live", "drive":true}},
		"agents":{"a":{"key":"a", "label":"Atlas", "machineId":"m", "workspaceId":"w1", "workspaceLabel":"Garden",
			"paneId":"p1", "terminalId":"t1", "agentKind":"pi", "freshness":"live"}}})
	for _i in 240:
		controls.advance(1.0 / 60.0)
	var paths := ["Garden/Plan.md", "Garden/History/Old.md", "Garden2/Other.md", "Inbox.md"]
	_check_aisle_shortcut(root, peer, paths)
	_key(root, KEY_B)
	check(InputMap.has_action("all_notes"), "B is a roaming notebook binding")
	_exercise(root, peer, paths)
	controls.free()
	card.free()
	loader.free()
	session.link = saved
	session.reduced_motion = reduced
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":{}, "agents":{}})


func _check_aisle_shortcut(root: Window, peer: Peer, paths: Array) -> void:
	var walk := controls.walk
	walk.body.global_position = Vector3(12.75, 0, 3.9)
	check(controls._floor_plan.room_at(walk.body.global_position) == -1, "outside the workspace")
	for target in controls._books:
		if target.room == 0:
			walk.eye.look_at(target.bounds.get_center())
			check(controls._action_target() == target, "the corner notebook is clickable from the aisle")
	_key(root, KEY_N, true, true)
	peer.received.emit({"type":"notes.result", "id":peer.frames.back().id, "paths":paths})
	check(controls.notes.list.item_count == 2, "aiming at the notebook opens Garden with Ctrl+Shift+N")
	_key(root, KEY_ESCAPE)
	walk.eye.look_at(walk.eye.global_position + Vector3.LEFT)
	_key(root, KEY_N, true, true)
	peer.received.emit({"type":"notes.result", "id":peer.frames.back().id, "paths":paths})
	check(controls.notes.list.item_count == 1, "looking away in the aisle still opens General")
	_key(root, KEY_ESCAPE)


func _browse(root: Window, peer: Peer, paths: Array) -> void:
	var notes := controls.notes
	check(notes.list.has_focus() and notes.page.index() == 0, "open on the first note in browse mode")
	_key(root, KEY_J)
	var old: Dictionary = peer.frames.back()
	check(str(old.get("path")) == str(paths[1]), "J previews the next note")
	_key(root, KEY_K)
	var current: Dictionary = peer.frames.back()
	check(str(current.get("path")) == str(paths[0]), "K previews the previous note")
	peer.received.emit({"type":"notes.result", "id":old.id, "text":"Late", "revision":"r0"})
	peer.received.emit({"type":"notes.result", "id":current.id, "text":"Plan", "revision":"r1"})
	check(notes.list.has_focus() and notes.editor.text == "Plan", "preview keeps focus on the index")
	_key(root, KEY_SLASH)
	check(notes.page.search.has_focus(), "slash focuses search")
	notes.page.search.text = "Old"
	notes.page.search.text_changed.emit("Old")
	_key(root, KEY_ENTER)
	current = peer.frames.back()
	check(str(current.get("path")) == str(paths[1]), "Enter opens the matching note")
	peer.received.emit({"type":"notes.result", "id":peer.frames.back().id, "text":"History\n- [ ] Seeds", "revision":"r2"})
	check(notes.editor.has_focus(), "Enter moves to writing")
	notes.editor.set_caret_line(1)
	notes.editor.set_caret_column(7)
	_key(root, KEY_ENTER, true)
	check(notes.editor.text == "History\n- [x] Seeds", "Ctrl+Enter checks a task without a newline")
	_key(root, KEY_S, true)
	peer.received.emit({"type":"notes.result", "id":peer.frames.back().id, "revision":"r3"})
	_key(root, KEY_ESCAPE)
	check(notes.visible and notes.list.has_focus(), "Escape leaves writing")
	_key(root, KEY_ESCAPE)
	check(not notes.visible, "Escape closes from index")
	_key(root, KEY_B)
	peer.received.emit({"type":"notes.result", "id":peer.frames.back().id, "paths":[paths[1], paths[0]]})
	current = peer.frames.back()
	check(str(current.get("path")) == str(paths[1]), "restore by path after reordering")
	peer.received.emit({"type":"notes.result", "id":peer.frames.back().id, "text":"History\n- [x] Seeds", "revision":"r3"})
	check(notes.editor.get_caret_line() == 1 and notes.editor.get_caret_column() == 7, "resume at saved caret")
	_check_editing(root, peer)
	_key(root, KEY_ESCAPE)


func _check_editing(root: Window, peer: Peer) -> void:
	var notes := controls.notes
	# The synchronous runner doesn't wait for the container layout pass.
	notes.list.position.y = 180
	notes.list.size = Vector2(320, 200)
	notes.list.force_update_list_size()
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = notes.list.get_global_transform_with_canvas() * notes.list.get_item_rect(0).get_center()
	click.pressed = true
	root.push_input(click)
	click.pressed = false
	root.push_input(click)
	check(notes.editor.has_focus(), "one click edits the bookmarked row")
	if not notes.editor.has_focus():
		_key(root, KEY_ENTER)
	notes.editor.set_caret_line(0)
	_key(root, KEY_ENTER, true)
	check(notes.editor.text == "History\n\n- [x] Seeds", "Ctrl+Enter inserts a line outside a task")
	_key(root, KEY_S, true)
	peer.received.emit({"type":"notes.result", "id":peer.frames.back().id, "revision":"r4"})
	_key(root, KEY_ESCAPE)


func _exercise(root: Window, peer: Peer, paths: Array) -> void:
	var notes := controls.notes
	check(notes.visible and not controls._roaming(), "B opens all notes and pauses movement")
	peer.received.emit({"type":"notes.result", "id":peer.frames.back().id, "paths":paths})
	check(notes.list.item_count == 4, "all folders available")
	_browse(root, peer, paths)
	_key(root, KEY_TAB)
	controls._goal = controls.pointer.current
	controls._arrived()
	check(controls.walk.seated, "seated at a workspace")
	peer.received.emit({"type":"terminal.state", "agent_key":"a", "ready":true, "input_id":"grant"})
	peer.frames.clear()
	_key(root, KEY_B)
	check(not peer.frames.is_empty() and str(peer.frames.back().type) == "terminal.key", "B reaches the terminal")
	check(not notes.visible, "plain B belongs to the seated terminal")
	_key(root, KEY_N, true, true)
	check(notes.visible, "Ctrl+Shift+N works while seated")
	peer.received.emit({"type":"notes.result", "id":peer.frames.back().id, "paths":paths})
	check(notes.list.item_count == 2, "workspace includes nested notes and excludes similar names")
	notes.general.pressed.emit()
	check(notes.list.item_count == 1, "general shows only root notes")
	notes.list.item_selected.emit(0)
	peer.received.emit({"type":"notes.result", "id":"late", "text":"Wrong", "revision":"old"})
	check(notes.editor.text.is_empty(), "stale reply ignored")
	peer.received.emit({"type":"notes.result", "id":peer.frames.back().id, "text":"Draft\r\nSecond", "revision":"r1"})
	check(notes.editor.text == "Draft\nSecond", "opened full note")
	peer.frames.clear()
	_key(root, KEY_B)
	check(peer.frames.is_empty() and notes.editor.text.contains("b"), "typing stays in the notebook")
	notes.editor.text = "Edited\nSecond"
	_key(root, KEY_ESCAPE)
	check(notes.visible, "Escape protects unsaved text")
	_key(root, KEY_S, true)
	check(peer.frames.size() == 1 and str(peer.frames[0].type) == "notes.save" and str(peer.frames[0].path) == "Inbox.md"
		and str(peer.frames[0].text) == "Edited\r\nSecond", "only a save reaches the companion")
	peer.received.emit({"type":"notes.result", "id":peer.frames.back().id, "error":"changed"})
	check(notes.editor.text == "Edited\nSecond" and notes.editor.editable, "failed save preserves draft")
	_key(root, KEY_S, true)
	peer.received.emit({"type":"notes.result", "id":peer.frames.back().id, "revision":"r2"})
	_key(root, KEY_ESCAPE)
	check(not notes.visible and controls.walk.seated, "saved note returns to the desk")
	_key(root, KEY_N, true, true)
	peer.received.emit({"type":"notes.result", "id":peer.frames.back().id, "paths":paths})
	_key(root, KEY_N, true)
	check(notes.editor.editable, "new page is writable")
	if not notes.editor.editable:
		return
	var title := root.gui_get_focus_owner() as LineEdit
	title.text = "Seed   list"
	notes.editor.text = "# Plants\n- [ ] **Basil**"
	notes.editor.text_changed.emit()
	var timer: Timer = notes.get("_autosave")
	check(not timer.is_stopped(), "typing schedules a save")
	timer.timeout.emit()
	var create: Dictionary = peer.frames.back()
	check(str(create.type) == "notes.create" and str(create.path) == "Garden/Seed list.md" and str(create.text) == notes.editor.text, "workspace draft uses LF")
	notes.editor.text += "\nMore"
	notes.editor.text_changed.emit()
	_key(root, KEY_ESCAPE)
	check(notes.visible, "pending create protects edits")
	peer.received.emit({"type":"notes.result", "id":create.id, "revision":"v1"})
	check(not timer.is_stopped() and notes.list.item_count == 3, "created and still dirty")
	timer.timeout.emit()
	var save: Dictionary = peer.frames.back()
	check(str(save.type) == "notes.save" and str(save.revision) == "v1" and str(save.text).ends_with("More"), "save edits made during create")
	peer.received.emit({"type":"notes.result", "id":save.id, "revision":"v2"})
	notes.editor.call("toggle_task", 1)
	check(notes.editor.text.contains("- [x] **Basil**"), "task toggle preserves Markdown")
	timer.timeout.emit()
	peer.received.emit({"type":"notes.result", "id":peer.frames.back().id, "error":"changed"})
	check(timer.is_stopped() and notes.editor.editable, "conflict keeps draft and pauses autosave")
	_key(root, KEY_D, true, true)
	_key(root, KEY_D, true, true)
	peer.received.emit({"type":"notes.result", "id":peer.frames.back().id, "text":"Reloaded", "revision":"v3"})
	notes.general.pressed.emit()
	notes.page.create.pressed.emit()
	notes.page.title.text = "Inbox"
	notes.editor.text = "Keep me"
	_key(root, KEY_S, true)
	check(str(peer.frames.back().path) == "Inbox.md", "general uses root")
	peer.received.emit({"type":"notes.result", "id":peer.frames.back().id, "error":"taken"})
	check(notes.page.title.editable and notes.editor.text == "Keep me", "duplicate keeps the page and unlocks the title")
	notes.page.title.text = "Fresh"
	_key(root, KEY_S, true)
	peer.received.emit({"type":"notes.result", "id":peer.frames.back().id, "revision":"fresh"})
	_key(root, KEY_ESCAPE)
	_key(root, KEY_ESCAPE)
	check(not notes.visible, "recovered by choosing another title")


func test_literal_tasks_do_not_toggle_in_code() -> void:
	var field := preload("res://core/interaction/journal_editor.gd").new()
	var root := (Engine.get_main_loop() as SceneTree).root
	root.add_child(field)
	field.size = Vector2(500, 500)
	for fence: String in ["```", "~~~~"]:
		field.text = fence + "md\n- [ ] Example\n" + fence + "\n- [ ] Real"
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = true
		click.position = field._box(1, 2).get_center()
		field._gui_input(click)
		check(field.get_line(1) == "- [ ] Example", "clicking inside a code sample leaves its text alone")
		field.toggle_task(1)
		check(field.get_line(1) == "- [ ] Example", "a template is literal")
		field.toggle_task(3)
		check(field.get_line(3) == "- [x] Real", "a task after the fence still toggles")
		field.set_line(0, "Outside")
		field.toggle_task(1)
		check(field.get_line(1) == "- [x] Example", "removing a fence immediately re-enables the task")
	field.free()
