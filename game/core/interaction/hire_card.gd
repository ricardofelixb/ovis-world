extends CanvasLayer

const Binder = preload("res://core/presentation/desk_binder.gd")
const SessionState = preload("res://core/session.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const UNKNOWN := "Start unknown. Check Ovis before hiring again."
const NEW_WORKSPACE := &"__new_workspace__"
const STATES := {"held":"Ovis held the assignment for review.", "queued":"Ovis queued the assignment.",
	"failed":"The assignment failed. Check Ovis."}
enum Phase { CLOSED, LOADING, CHOOSING, SENDING }

static var _serial := 0
var _phase := Phase.CLOSED
var _session: SessionState
var _binder: Binder
var _floor: int
var _desk: int
var _room: Dictionary
var _id := ""
var _confirmed := {}
var _assigned := false
var _direct_new := false
var _confirm_new_workspace := false
var _dir_request_id := ""
var _dir_loaded := false
var _dir_path := ""
var _dir_parent: Variant = null
var _dir_home := ""
var _dir_entries: PackedStringArray = PackedStringArray()
var _dir_truncated := false
var _timeout := Timer.new()
var _dir_timeout := Timer.new()
var _identifier := RegEx.create_from_string(r"^[A-Za-z0-9_.:-]{1,128}\z")
var _controls := RegEx.create_from_string(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]")
var _line_controls := RegEx.create_from_string(r"[\x00-\x1f\x7f-\x9f]")
var _panel := PanelContainer.new()
var _address := Label.new()
var _title := Label.new()
var _status := Label.new()
var _form := VBoxContainer.new()
var _subtitle := Label.new()
var _workspace := OptionButton.new()
var _workspace_label: Label
var _folder_box := VBoxContainer.new()
var _up := Button.new()
var _home_btn := Button.new()
var _path_input := LineEdit.new()
var _open_btn := Button.new()
var _filter_input := LineEdit.new()
var _folder_list := ItemList.new()
var _dir_status := Label.new()
var _workspace_name := LineEdit.new()
var _agent := OptionButton.new()
var _task := LineEdit.new()
var _hire := Button.new()
var _close := Button.new()
var _notice := Label.new()
var _dismiss := Timer.new()


func setup(session: SessionState, binder: Binder) -> void:
	_session = session
	_binder = binder
	hide()
	layer = 4
	_build()
	_session.link.received.connect(_receive)
	add_child(_timeout)
	_timeout.one_shot = true
	_timeout.timeout.connect(func() -> void:
		_finish(UNKNOWN if _phase == Phase.SENDING else "Ovis did not return options in time."))
	_folder_box.add_child(_dir_timeout)
	_dir_timeout.one_shot = true
	_dir_timeout.timeout.connect(_on_dir_timeout)
	_workspace.item_selected.connect(_on_workspace_selected)
	_up.pressed.connect(func() -> void:
		if _dir_parent is String and not str(_dir_parent).is_empty():
			_browse(str(_dir_parent)))
	_home_btn.pressed.connect(func() -> void:
		if not _dir_home.is_empty():
			_browse(_dir_home))
	_open_btn.pressed.connect(func() -> void: _browse(_path_input.text.strip_edges()))
	_path_input.text_changed.connect(func(_text: String) -> void: _update())
	_path_input.text_submitted.connect(func(text: String) -> void: _browse(text.strip_edges()))
	_filter_input.text_changed.connect(func(_text: String) -> void: _render_folders())
	_folder_list.item_clicked.connect(func(index: int, _at: Vector2, button: int) -> void:
		if button == MOUSE_BUTTON_LEFT:
			_activate_folder(index))
	_folder_list.item_activated.connect(_activate_folder)
	_workspace_name.text_changed.connect(func(_text: String) -> void: _update())
	_agent.item_selected.connect(_update)
	_task.text_changed.connect(func(_text: String) -> void: _update())
	_hire.pressed.connect(_confirm)
	_close.pressed.connect(close)
	get_viewport().size_changed.connect(_resize)
	_resize()


func open(stamp: Array) -> void:
	if _phase == Phase.SENDING:
		_flash("Waiting for Ovis to confirm your previous hire.")
		return
	_floor = stamp[0]
	_desk = stamp[1]
	var room: Dictionary = stamp[2]
	_room = room.duplicate()
	_direct_new = false
	if not _valid():
		return
	_address.text = "M E R I D I A N     /     F%02d   ·   DESK %02d" % [_floor, _desk]
	_title.text = "Hire agent"
	_start_open()


func open_new_workspace(machine_id: String) -> void:
	if _phase == Phase.SENDING:
		_flash("Waiting for Ovis to confirm your previous hire.")
		return
	_floor = 0
	_desk = 0
	_room = {"machine_id":machine_id, "workspace_id":""}
	_direct_new = true
	if not _valid():
		return
	_address.text = "M E R I D I A N     /     NEW WORKSPACE"
	_title.text = "New workspace"
	_start_open()


func _start_open() -> void:
	_reset_folder_picker()
	_subtitle.hide()
	_notice.hide()
	show()
	_wait("Checking Ovis for available agents…")
	_request(Phase.LOADING, {"type":"hire.options"})


func _valid() -> bool:
	if not _valid_id(_room.get("machine_id")):
		return false
	if _desk == 0:
		return _binder.can_drive_machine(str(_room.machine_id))
	return _floor == _binder.current_floor and _binder.vacancy(_floor, _desk) == _room


func revalidate() -> void:
	if visible and not _valid():
		close()
	# Losing the seat doesn't revoke a confirmed request. Only the link can
	# lose its receipt; keep listening even if the operator has walked away.
	if _phase == Phase.SENDING and _session.link.state != SessionState.Link.State.READY:
		_finish(UNKNOWN)


func close() -> void:
	for picker: OptionButton in [_workspace, _agent]:
		picker.get_popup().hide()
	for edit: LineEdit in [_path_input, _filter_input, _workspace_name, _task]:
		edit.get_menu().hide()
	_task.text = ""
	_reset_folder_picker()
	if _phase != Phase.SENDING:
		_phase = Phase.CLOSED
		_timeout.stop()
	hide()


func _reset_folder_picker() -> void:
	_dir_timeout.stop()
	_dir_request_id = ""
	_dir_loaded = false
	_dir_path = ""
	_dir_parent = null
	_dir_home = ""
	_dir_entries = PackedStringArray()
	_dir_truncated = false
	_path_input.text = ""
	_filter_input.text = ""
	_workspace_name.text = ""
	_folder_list.clear()
	_dir_status.text = ""
	_up.disabled = true
	_home_btn.disabled = true
	_open_btn.disabled = false
	_folder_box.hide()


func _is_new_workspace() -> bool:
	return _workspace.selected > 0 and _workspace.get_selected_metadata() == NEW_WORKSPACE


static func _join_dir(base: String, child: String) -> String:
	if base.is_empty():
		return child
	var sep := "\\" if ("\\" in base and not "/" in base) else "/"
	if base.ends_with("/") or base.ends_with("\\"):
		return base + child
	return base + sep + child


func _on_workspace_selected(_index := 0) -> void:
	if _is_new_workspace():
		_folder_box.show()
		if not _dir_loaded and _dir_request_id.is_empty():
			_browse("")
	else:
		_dir_timeout.stop()
		_dir_request_id = ""
		_folder_box.hide()
	_update()
	_resize()


func _browse(path: String) -> void:
	if _phase != Phase.CHOOSING or not _valid():
		return
	if _line_controls.search(path) or path.to_utf16_buffer().size() > 8192:
		_dir_status.text = "Invalid folder path."
		return
	_serial += 1
	_dir_request_id = "hire-%d" % _serial
	_dir_timeout.start(10)
	_dir_status.text = "Loading folders…"
	_up.disabled = true
	_home_btn.disabled = true
	_open_btn.disabled = true
	var frame := {"v":1, "type":"hire.directories", "id":_dir_request_id, "machine_id":_room.machine_id}
	if not path.is_empty():
		frame.path = path
	_session.link.send(frame)
	_update()


func _on_dir_timeout() -> void:
	_dir_request_id = ""
	_open_btn.disabled = false
	_up.disabled = not (_dir_parent is String and not str(_dir_parent).is_empty())
	_home_btn.disabled = _dir_home.is_empty() or _dir_path == _dir_home
	_dir_status.text = "Ovis did not return folders in time."
	_update()


func _directory_list(frame: Dictionary) -> void:
	_dir_timeout.stop()
	_dir_request_id = ""
	if not _valid():
		close()
		return
	_open_btn.disabled = false
	if frame.has("error"):
		match frame.get("error"):
			"denied": _dir_status.text = "Ovis denied folder access."
			"not_found": _dir_status.text = "Folder not found."
			_: _dir_status.text = "Could not list folders."
		_up.disabled = not (_dir_parent is String and not str(_dir_parent).is_empty())
		_home_btn.disabled = _dir_home.is_empty() or _dir_path == _dir_home
		_update()
		return
	_dir_loaded = true
	_dir_path = str(frame.get("path", ""))
	_dir_parent = frame.get("parent")
	_dir_home = str(frame.get("home", ""))
	_dir_truncated = frame.get("truncated", false) == true
	_dir_entries = PackedStringArray()
	if frame.get("directories") is Array:
		for item: Variant in frame.directories:
			if item is String and not str(item).is_empty():
				_dir_entries.append(str(item))
	_path_input.text = _dir_path
	_filter_input.text = ""
	_up.disabled = not (_dir_parent is String and not str(_dir_parent).is_empty())
	_home_btn.disabled = _dir_home.is_empty() or _dir_path == _dir_home
	_render_folders()
	_update()


func _render_folders() -> void:
	_folder_list.clear()
	var needle := _filter_input.text.strip_edges().to_lower()
	for entry in _dir_entries:
		if needle.is_empty() or needle in entry.to_lower():
			_folder_list.add_item(entry)
			_folder_list.set_item_metadata(_folder_list.item_count - 1, entry)
	if _dir_entries.is_empty():
		_dir_status.text = "No subfolders"
	elif _folder_list.item_count == 0:
		_dir_status.text = "No matching folders"
	elif _dir_truncated:
		_dir_status.text = "List truncated — type a path to open deeper folders"
	else:
		_dir_status.text = "%d folder%s" % [_folder_list.item_count, "" if _folder_list.item_count == 1 else "s"]


func _activate_folder(index: int) -> void:
	if _phase != Phase.CHOOSING or not _dir_request_id.is_empty():
		return
	if index < 0 or index >= _folder_list.item_count:
		return
	var entry := str(_folder_list.get_item_metadata(index))
	_browse(_join_dir(_dir_path, entry))


func _input(event: InputEvent) -> void:
	if visible and (event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out")):
		get_viewport().set_input_as_handled()
		close()


# Let GUI controls edit and navigate first, but don't pass shortcuts to the world.
func _shortcut_input(_event: InputEvent) -> void:
	if visible:
		get_viewport().set_input_as_handled()


func _request(phase: Phase, frame: Dictionary) -> void:
	_phase = phase
	_serial += 1
	_id = "hire-%d" % _serial
	_timeout.start(15)
	_session.link.send(frame.merged({"v":1, "id":_id}))


func _receive(frame: Dictionary) -> void:
	if frame.get("v") != 1:
		return
	var frame_id: Variant = frame.get("id")
	if _phase == Phase.CHOOSING and not _dir_request_id.is_empty() and frame_id == _dir_request_id and frame.get("type") == "hire.directory_list":
		_directory_list(frame)
		return
	if frame_id != _id:
		return
	if _phase == Phase.LOADING and frame.type == "hire.catalog":
		_timeout.stop()
		if not _valid():
			close()
		else:
			_catalog(frame)
	elif _phase == Phase.SENDING and frame.type == "hire.result":
		_result(frame)


func _result(frame: Dictionary) -> void:
	match frame.get("status"):
		"started":
			for field: String in _confirmed:
				if frame.get(field) != _confirmed[field]:
					_finish(UNKNOWN)
					return
			if not _valid_id(frame.get("workspace_id")) or not _valid_id(frame.get("pane_id")):
				_finish(UNKNOWN)
				return
			var message := "Workspace and agent started." if _confirm_new_workspace else "Agent started."
			if _assigned:
				message += " " + str(STATES.get(frame.get("message_state"), "Assignment status unknown. Check Ovis."))
			_finish(message)
			if _desk > 0:
				_binder.place_hire(_floor, _desk, frame)
		"failed": _finish("Agent failed to start. The workspace is still open in Ovis." if _confirm_new_workspace
			else "Agent failed to start. The tab is still open in Ovis.")
		"denied": _finish("Ovis denied this hire. Check drive permissions.")
		"unavailable": _finish("This choice is no longer available or Ovis is busy.")
		_: _finish(UNKNOWN)


func _finish(message: String) -> void:
	_phase = Phase.CLOSED
	close()
	_flash(message)


func _valid_id(value: Variant) -> bool:
	return value is String and _identifier.search(str(value)) != null


func _reset(picker: OptionButton, prompt: String) -> void:
	picker.clear()
	picker.add_item(prompt)
	picker.set_item_disabled(0, true)
	picker.disabled = true


func _catalog(frame: Dictionary) -> void:
	var owner := {}
	if not frame.has("error") and frame.get("machines") is Array:
		for item: Variant in frame.machines:
			if not item is Dictionary:
				continue
			var pc: Dictionary = item
			if pc.get("id") != _room.machine_id:
				continue
			if not owner.is_empty():
				_finish("Ambiguous machine in Ovis.")
				return
			owner = pc
	if not owner.get("workspaces") is Array or not owner.get("agents") is Array:
		_finish("Ovis denied access." if frame.get("error") == "denied" else "No agents available for this room.")
		return
	var nameplate := Binder.Board.display_name(owner.get("name"), {"machineId":_room.machine_id})
	_reset(_workspace, "Select a workspace")
	_reset(_agent, "Select a harness")
	var workspaces: Array = owner.workspaces
	var agents: Array = owner.agents
	_fill(_workspace, workspaces, "id", "name", str(_room.workspace_id))
	_fill(_agent, agents, "kind", "label", "")
	var locked: bool = _room.workspace_id != ""
	if not locked:
		_workspace.add_item("New workspace…")
		_workspace.set_item_metadata(_workspace.item_count - 1, NEW_WORKSPACE)
		_workspace.disabled = false
	if locked and _workspace.selected <= 0:
		_finish("This room’s workspace is unavailable in Ovis.")
		return
	if _workspace.item_count == 1 or _agent.item_count == 1:
		_finish("No agents available for this room.")
		return
	# A locked room's workspace is context, not a choice.
	var place := Binder.Board.display_name(_workspace.text, {"machineId":_room.machine_id, "workspaceId":_room.workspace_id})
	_subtitle.text = " · ".join([nameplate if nameplate else "Machine"] + ([place] if locked and place else []))
	_subtitle.show()
	_workspace_label.visible = not locked
	_workspace.visible = not locked
	_phase = Phase.CHOOSING
	_form.show()
	_hire.show()
	if _direct_new and not locked:
		_workspace.select(_workspace.item_count - 1)
		_on_workspace_selected(_workspace.selected)
		_path_input.grab_focus()
	else:
		_folder_box.hide()
		_update()
		_resize()
		if locked:
			_agent.grab_focus()
		else:
			_workspace.grab_focus()


func _fill(picker: OptionButton, items: Array, field: String, label: String, locked: String) -> void:
	for item: Variant in items:
		if not item is Dictionary:
			continue
		var row: Dictionary = item
		if not _valid_id(row.get(field)) or (locked and row[field] != locked):
			continue
		picker.add_item(str(row.get(label, row[field])))
		picker.set_item_metadata(picker.item_count - 1, row[field])
	picker.disabled = picker.item_count == 1 or not locked.is_empty()
	picker.select(1 if locked and picker.item_count > 1 else 0)


func _update(_index := 0) -> void:
	var warning := ""
	var new_ws := _is_new_workspace()
	var cwd := _path_input.text.strip_edges() if new_ws else ""
	if new_ws:
		var ws_name := _workspace_name.text.strip_edges()
		if cwd.to_utf16_buffer().size() > 8192:
			warning = "Shorten the folder path."
		elif _line_controls.search(cwd):
			warning = "Remove control characters from the folder path."
		elif ws_name.to_utf16_buffer().size() > 160:
			warning = "Shorten the workspace name to 80 characters."
		elif _line_controls.search(ws_name):
			warning = "Remove control characters from the workspace name."
	if warning.is_empty():
		if _task.text.to_utf16_buffer().size() > 40000:
			warning = "Shorten the assignment to 20,000 characters."
		elif _controls.search(_task.text):
			warning = "Remove control characters from the assignment."
	_status.text = warning if warning else "Ovis may hold the assignment for review."
	if new_ws:
		_hire.disabled = not warning.is_empty() or _agent.selected <= 0 or cwd.is_empty() or not _dir_request_id.is_empty()
	else:
		_hire.disabled = not warning.is_empty() or _workspace.selected <= 0 or _agent.selected <= 0


func _confirm() -> void:
	if _phase != Phase.CHOOSING:
		return
	_update()
	if _hire.disabled:
		return
	if not _valid():
		close()
		return
	var request: Dictionary
	if _is_new_workspace():
		var cwd := _path_input.text.strip_edges()
		var ws_name := _workspace_name.text.strip_edges()
		_confirm_new_workspace = true
		_confirmed = {"machine_id":_room.machine_id, "kind":_agent.get_selected_metadata()}
		request = _confirmed.merged({"type":"hire.create_workspace", "cwd":cwd})
		if not ws_name.is_empty():
			request.label = ws_name
	else:
		_confirm_new_workspace = false
		_confirmed = {"machine_id":_room.machine_id, "workspace_id":_workspace.get_selected_metadata(), "kind":_agent.get_selected_metadata()}
		request = _confirmed.merged({"type":"hire.create"})
	_assigned = not _task.text.strip_edges().is_empty()
	if _assigned:
		request.first_message = _task.text
	_phase = Phase.SENDING
	close()
	_flash("Starting the workspace and agent in Ovis…" if _confirm_new_workspace
		else "Starting the agent in Ovis…")
	_request(Phase.SENDING, request)


func _wait(message: String) -> void:
	_form.hide()
	_hire.hide()
	_status.text = message
	_resize()
	_close.grab_focus()


func _flash(message: String) -> void:
	_notice.text = message
	_notice.show()
	_dismiss.start(8)


func _build() -> void:
	var shade := ColorRect.new()
	add_child(shade)
	shade.color = UiTheme.SCRIM
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.add_child(_panel)
	UiTheme.apply(_panel, 17)
	_panel.add_theme_stylebox_override("panel", UiTheme.box(UiTheme.INK, UiTheme.RIM, 24))
	var column := VBoxContainer.new()
	_panel.add_child(column)
	column.add_theme_constant_override("separation", 12)
	column.add_child(_address)
	_address.modulate = UiTheme.BRASS
	_title.text = "Hire agent"
	_title.modulate = UiTheme.IVORY
	var heading := VBoxContainer.new()
	heading.add_theme_constant_override("separation", 2)
	column.add_child(heading)
	heading.add_child(_title)
	heading.add_child(_subtitle)
	_subtitle.modulate = UiTheme.MUTED
	_subtitle.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	column.add_child(HSeparator.new())
	var scroll := ScrollContainer.new()
	scroll.follow_focus = true
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	_form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_form.add_theme_constant_override("separation", 8)
	scroll.add_child(_form)
	_workspace_label = _field("Workspace", _workspace)
	_build_folder_picker()
	_field("Agent harness", _agent)
	_field("Assignment   ·   optional", _task)
	_task.keep_editing_on_text_submit = true
	_task.placeholder_text = "What should the agent do first?"
	column.add_child(_status)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.modulate = UiTheme.TEXT_SOFT
	var actions := HBoxContainer.new()
	column.add_child(actions)
	actions.add_theme_constant_override("separation", 12)
	_hire.text = "Hire"
	_close.text = "Cancel"
	for button: Button in [_hire, _close]:
		actions.add_child(button)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.add_theme_stylebox_override("normal", UiTheme.box(UiTheme.BRASS if button == _hire else UiTheme.CONTROL, UiTheme.RIM, 10))
	_hire.add_theme_color_override("font_color", UiTheme.INK)
	_hire.add_theme_color_override("font_focus_color", UiTheme.INK)
	_hire.add_theme_color_override("font_hover_color", UiTheme.INK)
	_hire.add_theme_stylebox_override("hover", UiTheme.box(UiTheme.IVORY, UiTheme.RIM, 10))
	var notices := CanvasLayer.new()
	add_child(notices)
	notices.layer = 3
	notices.add_child(_notice)
	UiTheme.apply(_notice)
	_notice.hide()
	_notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_notice.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_notice.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_notice.add_theme_stylebox_override("normal", UiTheme.box(UiTheme.INK, UiTheme.RIM, 12))
	_notice.add_child(_dismiss)
	_dismiss.one_shot = true
	_dismiss.timeout.connect(_notice.hide)


func _build_folder_picker() -> void:
	_folder_box.hide()
	_folder_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_folder_box.add_theme_constant_override("separation", 6)
	_form.add_child(_folder_box)
	var folder_label := Label.new()
	folder_label.text = "Folder"
	folder_label.modulate = UiTheme.BRASS
	_folder_box.add_child(folder_label)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 6)
	_folder_box.add_child(bar)
	_up.text = "↑"
	_up.tooltip_text = "Parent folder"
	_up.custom_minimum_size = Vector2(36, 0)
	_home_btn.text = "~"
	_home_btn.tooltip_text = "Home folder"
	_home_btn.custom_minimum_size = Vector2(36, 0)
	_open_btn.text = "Open"
	for nav: Button in [_up, _home_btn, _open_btn]:
		nav.add_theme_stylebox_override("normal", UiTheme.box(UiTheme.CONTROL, UiTheme.BORDER_MUTED, 8))
		nav.add_theme_stylebox_override("disabled", UiTheme.box(UiTheme.CONTROL_DISABLED, UiTheme.BORDER_DISABLED, 8))
	_path_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_path_input.placeholder_text = "/path/to/folder"
	_path_input.keep_editing_on_text_submit = true
	_path_input.add_theme_stylebox_override("normal", UiTheme.box(UiTheme.INPUT, UiTheme.BORDER_MUTED, 8))
	bar.add_child(_up)
	bar.add_child(_home_btn)
	bar.add_child(_path_input)
	bar.add_child(_open_btn)
	_filter_input.placeholder_text = "Filter folders…"
	_filter_input.keep_editing_on_text_submit = true
	_filter_input.add_theme_stylebox_override("normal", UiTheme.box(UiTheme.INPUT_SUBTLE, UiTheme.BORDER_SUBTLE, 7))
	_folder_box.add_child(_filter_input)
	_folder_list.allow_reselect = true
	_folder_list.same_column_width = true
	_folder_list.add_theme_stylebox_override("panel", UiTheme.box(UiTheme.SURFACE_DEEP, UiTheme.BORDER_MUTED, 6))
	_folder_list.add_theme_color_override("guide_color", Color(0, 0, 0, 0))
	_folder_list.add_theme_color_override("font_color", UiTheme.IVORY)
	_folder_list.add_theme_color_override("font_selected_color", UiTheme.INK)
	_folder_list.add_theme_stylebox_override("selected", UiTheme.box(UiTheme.BRASS, UiTheme.RIM, 4))
	_folder_list.add_theme_stylebox_override("selected_focus", UiTheme.box(UiTheme.BRASS, UiTheme.IVORY, 4))
	_folder_box.add_child(_folder_list)
	_dir_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dir_status.modulate = UiTheme.MUTED
	_folder_box.add_child(_dir_status)
	var name_label := Label.new()
	name_label.text = "Workspace name   ·   optional"
	name_label.modulate = UiTheme.BRASS
	_folder_box.add_child(name_label)
	_workspace_name.placeholder_text = "Defaults to folder name"
	_workspace_name.keep_editing_on_text_submit = true
	_workspace_name.add_theme_stylebox_override("normal", UiTheme.box(UiTheme.INPUT, UiTheme.BORDER_MUTED, 8))
	_folder_box.add_child(_workspace_name)


func _field(title: String, field: Control) -> Label:
	var label := Label.new()
	label.text = title
	label.modulate = UiTheme.BRASS
	_form.add_child(label)
	_form.add_child(field)
	if field is OptionButton:
		var picker := field as OptionButton
		picker.fit_to_longest_item = false
		picker.clip_text = true
		picker.add_theme_color_override("font_disabled_color", UiTheme.TEXT_SOFT)
	field.add_theme_stylebox_override("normal", UiTheme.box(UiTheme.INPUT, UiTheme.BORDER_MUTED, 9))
	field.add_theme_stylebox_override("disabled", UiTheme.box(UiTheme.CONTROL_DISABLED, UiTheme.BORDER_DISABLED, 9))
	return label


func _resize() -> void:
	var screen := get_viewport().get_visible_rect().size
	var zoom := minf(_session.comfort.number("card_scale") / 100.0, maxf(1, minf(screen.x / 440, screen.y / 480)))
	_panel.theme.default_font_size = roundi(17 * zoom)
	_address.add_theme_font_size_override("font_size", roundi(13 * zoom))
	_title.add_theme_font_size_override("font_size", roundi(28 * zoom))
	_subtitle.add_theme_font_size_override("font_size", roundi(15 * zoom))
	_dir_status.add_theme_font_size_override("font_size", roundi(13 * zoom))
	_folder_list.custom_minimum_size = Vector2(0, roundi(126 * zoom))
	var height := 265
	if _form.visible:
		height = 760 if _folder_box.visible else 502 if _workspace.visible else 420
	var bounds := Vector2(520 * zoom, height * zoom).min(screen - Vector2.ONE * 32)
	# Measure wrapped text at the available width before the first layout.
	_status.size.x = maxf(1, bounds.x - 48)
	_panel.size = bounds
	_panel.position = ((screen - _panel.size) / 2).round()


func _exit_tree() -> void:
	var viewport := get_viewport()
	if viewport and viewport.size_changed.is_connected(_resize):
		viewport.size_changed.disconnect(_resize)
	if _session and _session.link.received.is_connected(_receive):
		_session.link.received.disconnect(_receive)
