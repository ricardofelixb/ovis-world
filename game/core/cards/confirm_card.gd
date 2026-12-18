extends "card_surface.gd"

signal input_started
signal sent(key: String, receipt: String)

const SessionState = preload("res://core/session.gd")
const UNKNOWN := "Outcome unknown, look at the terminal"
var mic := preload("res://core/voice/mic.gd").new()
var _session: SessionState
var _key := ""
var _binding := ""
var _terminal := ""
var _state: Dictionary = {}
var _result := ""
var _confirm_id := ""
var _requested := false
var _clip_id := 0
var _waiting := false
var _error := ""
var _draft := ""
var _hint_left := 0.0


func setup(session: SessionState) -> void:
	_session = session
	build_surface()
	add_child(mic)
	mic.setup(glyph)
	mic.limit_reached.connect(_release)
	# A SubViewport's contents remain visible in its tree when its 3D surface hides.
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			_cancel_take())
	discard_button.pressed.connect(discard)
	send_button.pressed.connect(confirm)
	editor.text_changed.connect(refresh)
	session.comfort.changed.connect(refresh)
	session.focus_changed.connect(_focus)
	session.link.received.connect(receive)
	session.link.state_changed.connect(refresh)
	session.mirror.changed.connect(refresh)
	_focus(session.focused_agent_key)


func _focus(key: String) -> void:
	discard()
	_key = key
	_state = {}
	_hint_left = 3.0
	refresh()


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
	input_started.emit()
	expanded = true
	_terminal = str(_row().terminalId)
	_binding = _target()
	var machine: Dictionary = _session.mirror.machines.get(_row().machineId, {})
	title.text = "%s   /   %s" % [_row().label, machine.get("name", _row().machineId)]
	if _state.get("pending", false):
		_show_prompt()
	refresh()
	editor.grab_focus()


func _process(delta: float) -> void:
	if visible and _hint_left > 0:
		_hint_left -= delta
		if _hint_left <= 0 and not expanded:
			hide()
	super(delta)


func refresh() -> void:
	visible = expanded or (_hint_left > 0 and _live())
	if not visible:
		return
	layout(_session.comfort.number("card_scale"))
	var voice := str(_state.get("voice", "Checking voice input…"))
	if not expanded:
		var code: Key = _session.comfort.keys.push_to_talk
		var key := OS.get_keycode_string(code)
		title.text = "Compose   ·   Enter" + ("       /       Talk   ·   " + key if voice.is_empty() else "")
		return
	if not _live() or _binding != _target() or _terminal != str(_row().get("terminalId")):
		_withdraw()
	var busy := mic.recording or _waiting or not _confirm_id.is_empty()
	var reason := str(_state.get("reason", "Checking session…"))
	var capabilities: Dictionary = _row().get("capabilities", {})
	if reason.is_empty() and not capabilities.get("send", false):
		reason = "Read-only access"
	editor.editable = _result.is_empty() and not busy and not _state.get("pending", false)
	send_button.disabled = not editor.editable or not reason.is_empty() or editor.text.strip_edges().is_empty()
	notice.text = _notice(busy, reason, voice)


func _notice(busy: bool, reason: String, voice: String) -> String:
	if not _result.is_empty():
		return _result
	if busy:
		return "Listening…" if mic.recording else ("Transcribing…" if _waiting else "Sending…")
	if not reason.is_empty():
		return reason
	if not _error.is_empty():
		return _error
	return voice if not voice.is_empty() else "Review before sending.   Ctrl+Enter to send"


func _withdraw() -> void:
	_cancel_take()
	if _result.is_empty():
		_result = "Session changed. Not sent." if _confirm_id.is_empty() else UNKNOWN


func confirm() -> void:
	refresh()
	if not expanded or send_button.disabled or _binding.is_empty():
		return
	_requested = _session.comfort.enabled("speak_replies")
	_confirm_id = Crypto.new().generate_random_bytes(16).hex_encode()
	refresh()
	_session.link.send({"v": 1, "type": "send.confirmed", "agent_key": _key, "target_binding": _binding,
		"confirm_id": _confirm_id, "text": editor.text, "speak": _requested})


func discard() -> void:
	if _requested and not _confirm_id.is_empty() and _result.is_empty() and _session.link.state == SessionState.Link.State.READY:
		_session.link.send({"v":1, "type":"speech.stop", "agent_key":_key})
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


func _update_prompt(frame: Dictionary) -> void:
	var was_pending: bool = _state.get("pending", false)
	_state = frame
	if not _result.is_empty() or not _confirm_id.is_empty():
		return
	if frame.pending:
		_cancel_take()
		if not was_pending:
			_draft = editor.text
			compose()
		if expanded:
			_show_prompt()
	elif was_pending:
		if _draft.is_empty():
			discard()
		else:
			editor.text = _draft
			editor.clear_undo_history()
			_draft = ""


func _transcript(frame: Dictionary) -> void:
	if frame.type == "voice.end":
		_waiting = false
		_error = str(frame.error)
		if not _error.is_empty():
			editor.clear()
	elif frame.has("delta"):
		editor.text += str(frame.delta)
	elif frame.has("final"):
		# Never substitute a polished paraphrase for the words being confirmed.
		editor.text = str(frame.final)


func receive(frame: Dictionary) -> void:
	match frame.type:
		"card.state":
			if frame.agent_key != _key:
				return
			_update_prompt(frame)
		"desk.terminal.status":
			if frame.get("agent_key") == _key and frame.has("next_agent_key"):
				if expanded:
					_withdraw()
				_key = str(frame.next_agent_key)
				_state = {}
				# Refresh the prompt watch without sharing a seen receipt.
				_session.link.send({"v": 1, "type": "focus.set", "agent_key": _key})
		"action.result":
			if _confirm_id.is_empty() or frame.confirm_id != _confirm_id:
				return
			_result = str(frame.message)
			if frame.get("outcome") == "sent" and _requested:
				sent.emit(_key, _confirm_id)
				_hint_left = 0.0
				discard()
		"voice.transcript", "voice.end":
			if not _waiting or frame.clip_id != _clip_id:
				return
			_transcript(frame)
		_:
			return
	refresh()


func _talk(event: InputEvent) -> void:
	var toggle := _session.comfort.enabled("toggle_push_to_talk")
	if event.is_echo() or (not event.is_pressed() and toggle):
		return
	if mic.recording:
		_release()
	elif event.is_pressed():
		compose()
		if editor.editable and editor.text.is_empty() and _state.get("voice") == "":
			mic.start()
			refresh()


func handle(event: InputEvent) -> bool:
	# Expiring the shortcut hint must not disable seated keyboard or pad input.
	if not is_visible_in_tree() and (expanded or not _live() or not get_parent_node_3d().is_visible_in_tree()):
		return false
	var shoulder := event is InputEventJoypadButton and (event as InputEventJoypadButton).button_index == JOY_BUTTON_RIGHT_SHOULDER and _session.comfort.enabled("gamepad")
	if shoulder or (event.is_action("push_to_talk") and (not expanded or mic.recording or not event is InputEventKey)):
		_talk(event)
		return true
	if not expanded:
		if event.is_action_pressed("activate") or (visible and event.is_action_pressed("point") and inside(event as InputEventMouse)):
			compose()
			return true
		return false
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out"):
		discard()
	elif event is InputEventKey and (event as InputEventKey).ctrl_pressed and event.is_action_pressed("ui_accept"):
		confirm()
	else:
		forward(event)
	return true


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_EXIT_TREE:
		_cancel_take()
