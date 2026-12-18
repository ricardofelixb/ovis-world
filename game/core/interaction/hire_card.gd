extends CanvasLayer

const Binder = preload("res://core/presentation/desk_binder.gd")
const SessionState = preload("res://core/session.gd")
const Palette = preload("res://core/arrival/floor_picker.gd")
const UNKNOWN := "Start unknown. Check Ovis before hiring again."
const STATES := {"held":"Ovis held the assignment for review.", "queued":"Ovis queued the assignment.",
	"failed":"The assignment failed. Check Ovis."}
enum Phase { CLOSED, LOADING, CHOOSING, SENDING, DONE }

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
var _timeout := Timer.new()
var _identifier := RegEx.create_from_string(r"^[A-Za-z0-9_.:-]{1,128}\z")
var _controls := RegEx.create_from_string(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]")
var _panel := PanelContainer.new()
var _address := Label.new()
var _title := Label.new()
var _status := Label.new()
var _form := VBoxContainer.new()
var _machine := OptionButton.new()
var _workspace := OptionButton.new()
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
	_machine.item_selected.connect(_choose_machine)
	_workspace.item_selected.connect(_update)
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
	_room = stamp[2]
	if not _valid():
		return
	_address.text = "M E R I D I A N     /     F%02d   ·   DESK %02d" % [_floor, _desk]
	_notice.hide()
	_close.text = "Cancel"
	show()
	_wait("Checking Ovis for available agents…")
	_request(Phase.LOADING, {"type":"hire.options"})


func _valid() -> bool:
	if _floor != _binder.current_floor or _binder.vacancy(_floor, _desk) != _room:
		return false
	if _phase == Phase.CHOOSING and _machine.selected > 0:
		var pc: Dictionary = _machine.get_selected_metadata()
		return _live(pc.id)
	return true


# In an empty room vacancy guarantees some live drive, not the one chosen.
func _live(id: Variant) -> bool:
	var row: Dictionary = _session.mirror.machines.get(id, {})
	return row.get("drive") == true and row.get("freshness") == "live" and row.get("state") == "connected"


func revalidate() -> void:
	if visible and _phase != Phase.DONE and not _valid():
		close()
	# Losing the seat doesn't revoke a confirmed request. Only the link can
	# lose its receipt; keep listening even if the operator has walked away.
	if _phase == Phase.SENDING and _session.link.state != SessionState.Link.State.READY:
		_finish(UNKNOWN)


func close() -> void:
	for picker: OptionButton in [_machine, _workspace, _agent]:
		picker.get_popup().hide()
	_task.get_menu().hide()
	_task.text = ""
	if _phase != Phase.SENDING:
		_phase = Phase.CLOSED
		_timeout.stop()
	hide()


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
	if frame.get("v") != 1 or frame.get("id") != _id:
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
			if not _valid_id(frame.get("pane_id")):
				_finish(UNKNOWN)
				return
			var message := "Agent started."
			if _assigned:
				message += " " + str(STATES.get(frame.get("message_state"), "Assignment status unknown. Check Ovis."))
			_finish(message)
			_binder.place_hire(_floor, _desk, frame)
		"failed": _finish("Agent failed to start. The tab is still open in Ovis.")
		"denied": _finish("Ovis denied this hire. Check drive permissions.")
		"unavailable": _finish("This choice is no longer available or Ovis is busy.")
		_: _finish(UNKNOWN)


func _finish(message: String) -> void:
	_timeout.stop()
	_phase = Phase.DONE
	_close.text = "Close"
	if visible:
		_wait(message)
	else:
		_flash(message)


func _valid_id(value: Variant) -> bool:
	return value is String and _identifier.search(str(value)) != null


func _reset(picker: OptionButton, prompt: String) -> void:
	picker.clear()
	picker.add_item(prompt)
	picker.set_item_disabled(0, true)
	picker.disabled = true


func _catalog(frame: Dictionary) -> void:
	_reset(_machine, "Select a machine")
	var locked: bool = _room.machine_id != ""
	if not frame.has("error") and frame.get("machines") is Array:
		for item: Variant in frame.machines:
			if not item is Dictionary:
				continue
			var pc: Dictionary = item
			if not _valid_id(pc.get("id")) or not _live(pc.id) or (locked and pc.id != _room.machine_id):
				continue
			if not pc.get("workspaces") is Array or not pc.get("agents") is Array or not pc.workspaces or not pc.agents:
				continue
			_machine.add_item(str(pc.get("name", "Machine")))
			_machine.set_item_metadata(_machine.item_count - 1, pc)
	if _machine.item_count == 1:
		_finish("Ovis denied access." if frame.get("error") == "denied" else "No agents available for this room.")
		return
	_phase = Phase.CHOOSING
	_machine.disabled = locked
	_machine.select(1 if locked else 0)
	_choose_machine(_machine.selected)
	if locked and _workspace.selected <= 0:
		_finish("This room’s workspace is unavailable in Ovis.")
		return
	_form.show()
	_hire.show()
	_resize()
	if locked:
		_agent.grab_focus()
	else:
		_machine.grab_focus()


func _choose_machine(index: int) -> void:
	_reset(_workspace, "Select a workspace")
	_reset(_agent, "Select a harness")
	if index > 0:
		var machine: Dictionary = _machine.get_selected_metadata()
		var workspaces: Array = machine.workspaces
		var agents: Array = machine.agents
		_fill(_workspace, workspaces, "id", "name", str(_room.workspace_id))
		_fill(_agent, agents, "kind", "label", "")
	_update()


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
	if _task.text.to_utf16_buffer().size() > 40000:
		warning = "Shorten the assignment to 20,000 characters."
	elif _controls.search(_task.text):
		warning = "Remove control characters from the assignment."
	_status.text = warning if warning else "Ovis may hold the assignment for review."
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
	var pc: Dictionary = _machine.get_selected_metadata()
	_confirmed = {"machine_id":pc.id, "workspace_id":_workspace.get_selected_metadata(), "kind":_agent.get_selected_metadata()}
	var request := _confirmed.merged({"type":"hire.create"})
	_assigned = not _task.text.strip_edges().is_empty()
	if _assigned:
		request.first_message = _task.text
	_task.text = ""
	_close.text = "Close"
	_wait("Starting the agent in Ovis… Closing this card will not cancel the hire.")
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


func _box(fill: Color, edge: Color, margin: int) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = fill
	box.border_color = edge
	box.set_border_width_all(1)
	box.set_corner_radius_all(8)
	box.set_content_margin_all(margin)
	return box


func _build() -> void:
	var shade := ColorRect.new()
	add_child(shade)
	shade.color = Color(0.01, 0.03, 0.05, 0.52)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.add_child(_panel)
	_panel.theme = Theme.new()
	_panel.add_theme_stylebox_override("panel", _box(Palette.INK, Palette.RIM, 24))
	var column := VBoxContainer.new()
	_panel.add_child(column)
	column.add_theme_constant_override("separation", 12)
	column.add_child(_address)
	_address.modulate = Palette.BRASS
	_title.text = "Hire agent"
	_title.modulate = Palette.IVORY
	column.add_child(_title)
	column.add_child(HSeparator.new())
	var scroll := ScrollContainer.new()
	scroll.follow_focus = true
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	_form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_form.add_theme_constant_override("separation", 8)
	scroll.add_child(_form)
	_field("Machine", _machine)
	_field("Workspace", _workspace)
	_field("Agent harness", _agent)
	_field("Assignment   ·   optional", _task)
	_task.keep_editing_on_text_submit = true
	_task.placeholder_text = "What should the agent do first?"
	column.add_child(_status)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.modulate = Color("c0d1ce")
	var actions := HBoxContainer.new()
	column.add_child(actions)
	actions.add_theme_constant_override("separation", 12)
	_hire.text = "Hire"
	for button: Button in [_hire, _close]:
		actions.add_child(button)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.add_theme_stylebox_override("normal", _box(Palette.BRASS if button == _hire else Color("253b40"), Palette.RIM, 10))
	_hire.add_theme_color_override("font_color", Palette.INK)
	_hire.add_theme_color_override("font_focus_color", Palette.INK)
	_hire.add_theme_color_override("font_hover_color", Palette.INK)
	_hire.add_theme_stylebox_override("hover", _box(Palette.IVORY, Palette.RIM, 10))
	var notices := CanvasLayer.new()
	add_child(notices)
	notices.layer = 3
	notices.add_child(_notice)
	_notice.hide()
	_notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_notice.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_notice.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_notice.add_theme_stylebox_override("normal", _box(Palette.INK, Palette.RIM, 12))
	_notice.add_child(_dismiss)
	_dismiss.one_shot = true
	_dismiss.timeout.connect(_notice.hide)


func _field(title: String, field: Control) -> void:
	var label := Label.new()
	label.text = title
	label.modulate = Palette.BRASS
	_form.add_child(label)
	_form.add_child(field)
	if field is OptionButton:
		var picker := field as OptionButton
		picker.fit_to_longest_item = false
		picker.clip_text = true
		picker.add_theme_color_override("font_disabled_color", Color("c0d1ce"))
	field.add_theme_stylebox_override("normal", _box(Color("20353a"), Color("536965"), 9))
	field.add_theme_stylebox_override("disabled", _box(Color("182a2e"), Color("354845"), 9))


func _resize() -> void:
	var screen := get_viewport().get_visible_rect().size
	var zoom := minf(_session.comfort.number("card_scale") / 100.0, maxf(1, minf(screen.x / 440, screen.y / 480)))
	_panel.theme.default_font_size = roundi(17 * zoom)
	_address.add_theme_font_size_override("font_size", roundi(13 * zoom))
	_title.add_theme_font_size_override("font_size", roundi(28 * zoom))
	var bounds := Vector2(520 * zoom, (610 if _form.visible else 265) * zoom).min(screen - Vector2.ONE * 32)
	# Measure wrapped text at the available width before the first layout.
	_status.size.x = maxf(1, bounds.x - 48)
	_panel.size = bounds
	_panel.position = ((screen - _panel.size) / 2).round()
