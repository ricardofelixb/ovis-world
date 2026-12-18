extends Sprite3D

const SessionState = preload("res://core/session.gd")
const UNKNOWN := "Outcome unknown, look at the terminal"
const BRASS := Color("ffda92")
var mic := preload("res://core/voice/mic.gd").new()
var title := Label.new()
var notice := Label.new()
var editor := TextEdit.new()
var send_button := Button.new()
var discard_button := Button.new()
var expanded := false
var _view := SubViewport.new()
var _theme := Theme.new()
var _session: SessionState
var _key := ""
var _binding := ""
var _terminal := ""
var _state: Dictionary = {}
var _result := ""
var _confirm_id := ""
var _clip_id := 0
var _waiting := false
var _error := ""
var _draft := ""


func setup(session: SessionState) -> void:
	_session = session
	_view.disable_3d = true
	add_child(_view)
	texture = _view.get_texture()
	texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	no_depth_test = true
	var panel := PanelContainer.new()
	_view.add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var paper := StyleBoxFlat.new()
	paper.bg_color = Color("131f2a")
	paper.border_color = BRASS
	paper.border_width_top = 3
	paper.set_content_margin_all(12)
	panel.add_theme_stylebox_override("panel", paper)
	panel.theme = _theme
	session.comfort.changed.connect(refresh)
	var stack := VBoxContainer.new()
	panel.add_child(stack)
	var head := HBoxContainer.new()
	stack.add_child(head)
	head.add_theme_constant_override("separation", 16)
	var glyph := Control.new()
	glyph.custom_minimum_size.x = 40
	glyph.draw.connect(func() -> void:
		glyph.draw_line(Vector2(20, 7), Vector2(20, 16), BRASS, 10, true)
		glyph.draw_arc(Vector2(20, 15), 10, 0, PI, 20, BRASS, 3, true)
		glyph.draw_line(Vector2(20, 25), Vector2(20, 31), BRASS, 3))
	head.add_child(glyph)
	add_child(mic)
	mic.setup(glyph)
	mic.limit_reached.connect(_release)
	# A SubViewport's contents remain visible in its tree when its 3D surface hides.
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			_cancel_take())
	title.modulate = BRASS
	title.clip_text = true
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	discard_button.text = "Discard"
	discard_button.pressed.connect(discard)
	head.add_child(discard_button)
	send_button.text = "Send"
	send_button.pressed.connect(confirm)
	head.add_child(send_button)
	send_button.custom_minimum_size.x = 124
	send_button.add_theme_color_override("font_color", BRASS)
	editor.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
	editor.placeholder_text = "Type your message"
	editor.text_changed.connect(refresh)
	editor.add_theme_color_override("font_readonly_color", Color.WHITE)
	notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	notice.modulate = BRASS
	stack.add_child(notice)
	stack.add_child(editor)
	session.focus_changed.connect(_focus)
	session.link.received.connect(receive)
	session.link.state_changed.connect(refresh)
	session.mirror.changed.connect(refresh)
	_focus(session.focused_agent_key)


func _focus(key: String) -> void:
	discard()
	_key = key
	_state = {}
	refresh()


func _process(_delta: float) -> void:
	if not visible:
		return
	var eye := get_parent() as Camera3D
	var size := get_viewport().get_visible_rect().size
	var height := 2 * 0.38 * tan(deg_to_rad(eye.fov / 2))
	pixel_size = minf(height / 810, height * size.aspect() * 0.94 / _view.size.x)
	var y := (pixel_size * _view.size.y - height) / 2 + height * 0.025
	position = Vector3(0, y if expanded else -y, -0.38)


func _row() -> Dictionary:
	return _session.mirror.agents.get(_key, {})


func _live() -> bool:
	return _session.link.state == SessionState.Link.State.READY and not _session.mirror.needs_snapshot \
		and _row().get("freshness") == "live" and not _row().get("helper", false)


func _target() -> String:
	var target: Variant = _row().get("target")
	return str(target.binding) if target is Dictionary else ""


func compose() -> void:
	if expanded or not _live():
		return
	expanded = true
	_terminal = str(_row().terminalId)
	_binding = _target()
	var machine: Dictionary = _session.mirror.machines.get(_row().machineId, {})
	title.text = "%s   /   %s" % [_row().label, machine.get("name", _row().machineId)]
	if _state.get("pending", false):
		_show_prompt()
	refresh()
	editor.grab_focus()


func refresh() -> void:
	visible = expanded or _live()
	if not visible:
		return
	var scale_percent := _session.comfort.number("card_scale")
	_theme.default_font_size = roundi(23 * scale_percent / 100.0)
	_view.size = Vector2i(910, 10 + scale_percent * 3 if expanded else 28 + roundi(scale_percent * 0.5))
	editor.visible = expanded
	send_button.visible = expanded
	discard_button.visible = expanded
	notice.visible = expanded
	var voice := str(_state.get("voice", "Checking voice input…"))
	if not expanded:
		var code: Key = _session.comfort.keys.push_to_talk
		var key := OS.get_keycode_string(code)
		title.text = "Compose   ·   Enter" + ("       /       Talk   ·   " + key if voice.is_empty() else "")
		return
	if not _live() or _binding != _target() or _terminal != str(_row().get("terminalId")):
		_cancel_take()
		if _result.is_empty():
			_result = "Session changed. Not sent." if _confirm_id.is_empty() else UNKNOWN
	var busy := mic.recording or _waiting or not _confirm_id.is_empty()
	var reason := str(_state.get("reason", "Checking session…"))
	var capabilities: Dictionary = _row().get("capabilities", {})
	if reason.is_empty() and not capabilities.get("send", false):
		reason = "Read-only access"
	editor.editable = _result.is_empty() and not busy and not _state.get("pending", false)
	send_button.disabled = not editor.editable or not reason.is_empty() or editor.text.strip_edges().is_empty()
	notice.text = _result
	if not _result.is_empty():
		return
	if busy:
		notice.text = "Listening…" if mic.recording else ("Transcribing…" if _waiting else "Sending…")
	elif not reason.is_empty():
		notice.text = reason
	elif not _error.is_empty():
		notice.text = _error
	else:
		notice.text = voice if not voice.is_empty() else "Review before sending.   Ctrl+Enter to send"


func confirm() -> void:
	refresh()
	if not expanded or send_button.disabled or _binding.is_empty():
		return
	_confirm_id = Crypto.new().generate_random_bytes(16).hex_encode()
	refresh()
	_session.link.send({"v": 1, "type": "send.confirmed", "agent_key": _key, "target_binding": _binding,
		"confirm_id": _confirm_id, "text": editor.text})


func discard() -> void:
	_cancel_take()
	expanded = false
	if editor.is_inside_tree():
		editor.release_focus()
	editor.clear()
	editor.clear_undo_history()
	_confirm_id = ""
	_binding = ""
	_result = ""
	_error = ""
	_draft = ""
	refresh()


func _cancel_take() -> void:
	mic.finish(true)
	if _waiting:
		_waiting = false
		editor.clear()
		if _session.link.state == SessionState.Link.State.READY:
			_session.link.send({"v": 1, "type": "voice.cancel"})


func _release() -> void:
	var wav := mic.finish()
	if not wav.is_empty():
		_clip_id += 1
		_waiting = true
		_session.link.clip(_clip_id, wav)
	refresh()


func _show_prompt() -> void:
	var options: Array = _state.options
	var question := str(_state.question) + "\n" + "\n".join(PackedStringArray(options))
	if editor.text != question:
		editor.text = question
		editor.clear_undo_history()


func receive(frame: Dictionary) -> void:
	match frame.type:
		"card.state":
			if frame.agent_key != _key:
				return
			var was_pending: bool = _state.get("pending", false)
			_state = frame
			if frame.pending and _result.is_empty() and _confirm_id.is_empty():
				_cancel_take()
				if not was_pending:
					_draft = editor.text
					compose()
				if expanded:
					_show_prompt()
			elif was_pending and not frame.pending:
				if _draft.is_empty():
					discard()
				else:
					editor.text = _draft
					editor.clear_undo_history()
					_draft = ""
		"desk.terminal.status":
			if frame.get("agent_key") == _key and frame.has("next_agent_key"):
				if expanded:
					_cancel_take()
					if _result.is_empty():
						_result = "Session changed. Not sent." if _confirm_id.is_empty() else UNKNOWN
				_key = str(frame.next_agent_key)
				_state = {}
				# The terminal has followed a switch, but its old prompt watch
				# cannot authorize this selection. Do not share a seen receipt.
				_session.link.send({"v": 1, "type": "focus.set", "agent_key": _key})
		"action.result":
			if _confirm_id.is_empty() or frame.confirm_id != _confirm_id:
				return
			_result = str(frame.message)
		"voice.transcript", "voice.end":
			if not _waiting or frame.clip_id != _clip_id:
				return
			if frame.type == "voice.end":
				_waiting = false
				_error = str(frame.error)
				if not _error.is_empty():
					editor.clear()
			elif frame.has("delta"):
				editor.text += str(frame.delta)
			elif frame.has("final"):
				editor.text = str(frame.final)
		_:
			return
	refresh()


func handle(event: InputEvent) -> bool:
	if not is_visible_in_tree():
		return false
	var shoulder := event is InputEventJoypadButton and (event as InputEventJoypadButton).button_index == JOY_BUTTON_RIGHT_SHOULDER and _session.comfort.enabled("gamepad")
	if shoulder or (event.is_action("push_to_talk") and (not expanded or mic.recording or not event is InputEventKey)):
		var toggle := _session.comfort.enabled("toggle_push_to_talk")
		if not event.is_echo() and (event.is_pressed() or not toggle):
			if mic.recording:
				_release()
			elif event.is_pressed():
				compose()
				if editor.editable and editor.text.is_empty() and _state.get("voice") == "":
					mic.start()
					refresh()
		return true
	if not expanded:
		if event.is_action_pressed("activate"):
			compose()
			return true
		if event.is_action_pressed("point") and _inside(event as InputEventMouse):
			compose()
			return true
		return false
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out"):
		discard()
	elif event is InputEventKey and (event as InputEventKey).ctrl_pressed and event.is_action_pressed("ui_accept"):
		confirm()
	elif event is InputEventMouse:
		var mouse := event.duplicate() as InputEventMouse
		mouse.position = _pixel(mouse)
		mouse.global_position = mouse.position
		_view.notify_mouse_entered()
		_view.push_input(mouse, true)
	else:
		_view.push_input(event, true)
	return true


func _pixel(event: InputEventMouse) -> Vector2:
	var eye := get_parent() as Camera3D
	var center := eye.unproject_position(global_position)
	var width := eye.unproject_position(to_global(Vector3.RIGHT * pixel_size)).x - center.x
	return (event.position - center) / width + Vector2(_view.size) / 2


func _inside(event: InputEventMouse) -> bool:
	return Rect2(Vector2.ZERO, _view.size).has_point(_pixel(event))


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_EXIT_TREE:
		_cancel_take()
