extends CanvasLayer

signal dismissed(agent_key: String)

const Binder = preload("res://core/presentation/desk_binder.gd")
const Board = preload("res://core/presentation/operations_board.gd")
const SessionState = preload("res://core/session.gd")
const UiTheme = preload("res://core/ui/theme.gd")

enum Phase { CLOSED, CONFIRMING, SENDING, ERROR }

static var _serial := 0
var _phase := Phase.CLOSED
var _session: SessionState
var _binder: Binder
var _agent_key := ""
var _stamp: Array = []
var _request_id := ""
var _timeout := Timer.new()
var _panel := PanelContainer.new()
var _title := Label.new()
var _warning := Label.new()
var _status := Label.new()
var _cancel := Button.new()
var _confirm_btn := Button.new()


static func can_dismiss_agent(session: SessionState, agent_key: String) -> bool:
	if not session or agent_key.is_empty():
		return false
	var link := session.link
	if link.state != SessionState.Link.State.READY or link.host_state not in ["", "connected"] or session.mirror.needs_snapshot:
		return false
	var row: Variant = session.mirror.agents.get(agent_key)
	if not row is Dictionary:
		return false
	var agent: Dictionary = row
	if agent.get("freshness") != "live" or Board._helper(agent) or session.is_agent_hidden(agent):
		return false
	for field: String in ["machineId", "paneId", "terminalId", "agentKind"]:
		var value: Variant = agent.get(field)
		if not value is String or str(value).is_empty():
			return false
	var pc: Variant = session.mirror.machines.get(agent.machineId)
	if not pc is Dictionary:
		return false
	var machine: Dictionary = pc
	return machine.get("drive") == true and machine.get("state", "connected") == "connected" \
		and machine.get("freshness", "live") == "live"


func setup(session: SessionState, binder: Binder) -> void:
	_session = session
	_binder = binder
	hide()
	layer = 4
	_build()
	_session.link.received.connect(_receive)
	_session.link.state_changed.connect(revalidate)
	_session.mirror.changed.connect(revalidate)
	_session.comfort.changed.connect(revalidate)
	add_child(_timeout)
	_timeout.one_shot = true
	_timeout.timeout.connect(func() -> void:
		if _phase == Phase.SENDING:
			_fail("Could not confirm close — check Ovis"))
	_cancel.pressed.connect(close)
	_confirm_btn.pressed.connect(_confirm)
	get_viewport().size_changed.connect(_resize)
	_resize()


func can_dismiss(agent_key: String) -> bool:
	return can_dismiss_agent(_session, agent_key)


func open(agent_key: String) -> void:
	if _phase == Phase.SENDING or not can_dismiss(agent_key):
		return
	_agent_key = agent_key
	_stamp = _identity(agent_key)
	_request_id = ""
	_phase = Phase.CONFIRMING
	var row: Dictionary = _session.mirror.agents[agent_key]
	_title.text = "Dismiss %s?" % Board.agent_label(row)
	_update_warning()
	_status.text = ""
	_status.hide()
	_cancel.disabled = false
	_confirm_btn.disabled = false
	show()
	_resize()
	_confirm_btn.grab_focus()


func close() -> void:
	if _phase != Phase.SENDING:
		_phase = Phase.CLOSED
		_timeout.stop()
		_agent_key = ""
		_stamp = []
		_request_id = ""
	hide()


func revalidate() -> void:
	if not visible and _phase != Phase.SENDING:
		return
	if _phase == Phase.SENDING:
		if _session.link.state != SessionState.Link.State.READY:
			_fail("Could not confirm close — check Ovis")
		return
	if _phase == Phase.CONFIRMING:
		if _identity(_agent_key) != _stamp:
			close()
		else:
			_update_warning()


func _identity(agent_key: String) -> Array:
	if not can_dismiss(agent_key):
		return []
	var row: Dictionary = _session.mirror.agents[agent_key]
	var target: Dictionary = row.target if row.get("target") is Dictionary else {}
	return [row.get("machineId"), row.get("paneId"), row.get("terminalId"), row.get("agentKind"), target.get("binding")]


func _active_helpers(agent_key: String) -> int:
	var agents := _session.mirror.agents
	var keys: Array = _binder.seating.helpers(agent_key) if _binder else []
	if keys.is_empty():
		var row: Dictionary = agents.get(agent_key, {})
		var listed: Variant = row.get("helpers", [])
		if listed is Array:
			for h: Variant in listed:
				if h is String and agents.has(h) and not keys.has(h):
					keys.append(h)
		for k: String in agents:
			var a: Dictionary = agents[k]
			if a.get("parentKey") == agent_key and not keys.has(k):
				keys.append(k)
	var count := 0
	for k: Variant in keys:
		var member: Variant = agents.get(k)
		if member is Dictionary:
			var d: Dictionary = member
			if d.get("freshness", "live") == "live":
				count += 1
	return count


func _update_warning() -> void:
	var row: Dictionary = _session.mirror.agents.get(_agent_key, {})
	var parts := PackedStringArray()
	if row.get("attention") == "working":
		parts.append("Still working")
	var helpers := _active_helpers(_agent_key)
	if helpers > 0:
		parts.append("%d active helper%s" % [helpers, "" if helpers == 1 else "s"])
	_warning.text = " · ".join(parts)
	_warning.visible = not parts.is_empty()


func _confirm() -> void:
	if _phase != Phase.CONFIRMING:
		return
	if _identity(_agent_key) != _stamp:
		close()
		return
	_serial += 1
	_request_id = "dismiss-%d" % _serial
	_phase = Phase.SENDING
	_cancel.disabled = true
	_confirm_btn.disabled = true
	_status.text = "Dismissing…"
	_status.show()
	_resize()
	_timeout.start(20.0)
	_session.link.send({"v":1, "type":"agent.dismiss", "id":_request_id,
		"agent_key":_agent_key, "machine_id":_stamp[0], "pane_id":_stamp[1], "terminal_id":_stamp[2]})


func _receive(frame: Dictionary) -> void:
	if frame.get("v") != 1:
		return
	if frame.get("type") == "link.state":
		revalidate()
		return
	if _phase != Phase.SENDING or frame.get("type") != "agent.dismiss.result" or frame.get("id") != _request_id:
		return
	_timeout.stop()
	match frame.get("status"):
		"closed":
			var key := _agent_key
			_phase = Phase.CLOSED
			close()
			dismissed.emit(key)
		"denied": _fail("Permission denied")
		"unavailable": _fail("Agent is no longer there")
		"unknown": _fail("Could not confirm close — check Ovis")
		_: _fail("Could not close agent")


func _fail(message: String) -> void:
	_phase = Phase.ERROR
	_timeout.stop()
	_status.text = message
	_status.show()
	_confirm_btn.disabled = true
	_cancel.disabled = false
	_resize()
	if visible:
		_cancel.grab_focus()


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out"):
		get_viewport().set_input_as_handled()
		if _phase != Phase.SENDING:
			close()
	elif event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and not k.get_modifiers_mask() and k.keycode in [KEY_ENTER, KEY_KP_ENTER]:
			get_viewport().set_input_as_handled()
			if _phase == Phase.CONFIRMING and not _cancel.has_focus():
				_confirm()
			elif _phase != Phase.SENDING:
				close()


func _shortcut_input(_event: InputEvent) -> void:
	if visible:
		get_viewport().set_input_as_handled()


func _style_btn(button: Button, normal: Color, hover: Color, edge: Color, disabled: Color, disabled_edge: Color) -> void:
	button.add_theme_stylebox_override("normal", UiTheme.box(normal, edge, 9))
	button.add_theme_stylebox_override("hover", UiTheme.box(hover, UiTheme.IVORY, 9))
	button.add_theme_stylebox_override("pressed", UiTheme.box(normal, UiTheme.IVORY, 9))
	button.add_theme_stylebox_override("focus", UiTheme.box(normal, UiTheme.IVORY, 9))
	button.add_theme_stylebox_override("disabled", UiTheme.box(disabled, disabled_edge, 9))


func _build() -> void:
	var shade := ColorRect.new()
	add_child(shade)
	shade.color = UiTheme.SCRIM
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.add_child(_panel)
	UiTheme.apply(_panel, 16)
	_panel.add_theme_stylebox_override("panel", UiTheme.box(UiTheme.INK, UiTheme.RIM, 22))
	var column := VBoxContainer.new()
	_panel.add_child(column)
	column.add_theme_constant_override("separation", 10)
	_title.modulate = UiTheme.IVORY
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	column.add_child(_title)
	for label: Label in [_warning, _status]:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.hide()
		column.add_child(label)
	_warning.modulate = UiTheme.MUTED
	_status.modulate = UiTheme.BRASS
	var actions := HBoxContainer.new()
	column.add_child(actions)
	actions.add_theme_constant_override("separation", 12)
	_cancel.text = "Cancel"
	_confirm_btn.text = "Dismiss"
	for button: Button in [_cancel, _confirm_btn]:
		actions.add_child(button)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_btn(_cancel, UiTheme.CONTROL, UiTheme.CONTROL_HOVER, UiTheme.RIM, UiTheme.CONTROL_DISABLED, UiTheme.BORDER_DISABLED)
	_style_btn(_confirm_btn, UiTheme.DANGER, UiTheme.DANGER_HOVER, UiTheme.DANGER_BORDER, UiTheme.DANGER_DISABLED, UiTheme.DANGER_DISABLED_BORDER)
	for color_name: String in ["font_color", "font_focus_color", "font_hover_color"]:
		_confirm_btn.add_theme_color_override(color_name, UiTheme.IVORY)


func _resize() -> void:
	var screen := get_viewport().get_visible_rect().size
	var zoom := minf(_session.comfort.number("card_scale") / 100.0, maxf(1.0, minf(screen.x / 440.0, screen.y / 480.0)))
	_panel.theme.default_font_size = roundi(16 * zoom)
	_title.add_theme_font_size_override("font_size", roundi(22 * zoom))
	for label: Label in [_warning, _status]:
		label.add_theme_font_size_override("font_size", roundi(14 * zoom))
	var width := minf(460.0 * zoom, screen.x - 32.0)
	_warning.custom_minimum_size.x = maxf(1.0, width - 44.0)
	_status.custom_minimum_size.x = maxf(1.0, width - 44.0)
	_panel.custom_minimum_size = Vector2(width, 0.0)
	_panel.reset_size()
	_panel.size = Vector2(width, minf(maxf(_panel.get_combined_minimum_size().y, 128.0 * zoom), screen.y - 32.0))
	_panel.position = ((screen - _panel.size) / 2.0).round()


func _exit_tree() -> void:
	var viewport := get_viewport()
	if viewport and viewport.size_changed.is_connected(_resize):
		viewport.size_changed.disconnect(_resize)
	if _session:
		if _session.link.received.is_connected(_receive):
			_session.link.received.disconnect(_receive)
		if _session.link.state_changed.is_connected(revalidate):
			_session.link.state_changed.disconnect(revalidate)
		if _session.mirror.changed.is_connected(revalidate):
			_session.mirror.changed.disconnect(revalidate)
		if _session.comfort.changed.is_connected(revalidate):
			_session.comfort.changed.disconnect(revalidate)
