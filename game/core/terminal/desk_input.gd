extends CanvasLayer

signal submitted(agent_key: String, input_id: String)
signal input_started
signal stand_requested
signal dismiss_requested

const SessionState = preload("res://core/session.gd")
const DismissCard = preload("res://core/interaction/dismiss_card.gd")
const NAMED := {KEY_ENTER:"Enter", KEY_KP_ENTER:"Enter", KEY_TAB:"Tab", KEY_BACKSPACE:"Backspace",
	KEY_DELETE:"Delete", KEY_INSERT:"Insert", KEY_HOME:"Home", KEY_END:"End", KEY_LEFT:"Left",
	KEY_RIGHT:"Right", KEY_UP:"Up", KEY_DOWN:"Down", KEY_PAGEUP:"PageUp", KEY_PAGEDOWN:"PageDown"}
const READ_ONLY := "Terminal is read-only"
const RESIZE_DEBOUNCE := 0.1
var mic := preload("res://core/voice/mic.gd").new()
var notice := Label.new()
var seated_panel := preload("seated_panel.gd").new()
var screen := preload("fullscreen.gd").new()
var _timer := Timer.new()
var _resize_timer := Timer.new()
var _session: SessionState
var _owner := ""
var _identity: Array = []
var _id := ""
var _held := {}
static var _serial := 0
var _take := 0
var _button := -1
var _focused := true
var _can_restore: Callable
var _restore_key := ""
var _restore_fullscreen := false
static var _blur_serial := 0
var _blur_fence := ""
var _seated_mode := false
var _folding_depart := false
var _font_size := 16
var _last_sent_size := Vector2i.ZERO


func setup(session: SessionState, can_restore := Callable()) -> void:
	_session = session
	_can_restore = can_restore
	_font_size = _session.comfort.number("terminal_font_size")
	add_child(seated_panel)
	seated_panel.scroll.connect(_scroll)
	seated_panel.dismiss_requested.connect(dismiss_requested.emit)
	seated_panel.visibility_changed.connect(_sync_monitor_obscured)
	seated_panel.resized.connect(_on_surface_resized)
	seated_panel.setup(_session.terminal_view, _session.comfort.number("caption_size"))
	add_child(screen)
	screen.scroll.connect(_scroll)
	screen.visibility_changed.connect(_sync_monitor_obscured)
	screen.resized.connect(_on_surface_resized)
	screen.setup(_session.terminal_view, _session.comfort.number("caption_size"))
	add_child(notice)
	notice.hide()
	notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	notice.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	notice.grow_horizontal = Control.GROW_DIRECTION_BOTH
	notice.grow_vertical = Control.GROW_DIRECTION_BEGIN
	notice.modulate = Color("ffda92")
	notice.add_theme_constant_override("outline_size", 6)
	add_child(_timer)
	_timer.one_shot = true
	_timer.timeout.connect(notice.hide)
	add_child(_resize_timer)
	_resize_timer.one_shot = true
	_resize_timer.timeout.connect(_flush_resize)
	var glyph := Label.new()
	add_child(glyph)
	glyph.text = "●  Listening   ·   Esc cancel"
	glyph.modulate = notice.modulate
	glyph.add_theme_constant_override("outline_size", 6)
	glyph.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	glyph.grow_horizontal = Control.GROW_DIRECTION_BOTH
	glyph.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(mic)
	mic.setup(glyph)
	mic.limit_reached.connect(_release)
	visibility_changed.connect(func() -> void:
		if not visible:
			discard_blurred_view()
			close())
	session.blurring.connect(_remember_blurred_view)
	session.focus_changed.connect(func(key: String) -> void:
		if not key.is_empty() or _session.desk_agent_key.is_empty():
			discard_blurred_view()
		if key.is_empty() and _folding_depart:
			_folding_depart = false
			return
		_folding_depart = false
		if _session.desk_agent_key.is_empty():
			_seated_mode = false
		close())
	session.link.received.connect(_receive)
	session.link.state_changed.connect(_validate)
	session.mirror.changed.connect(_validate)
	session.comfort.changed.connect(_on_comfort_changed)


func _hint(text: String) -> void:
	notice.add_theme_font_size_override("font_size", _session.comfort.number("caption_size"))
	notice.text = text
	notice.show()
	_timer.start(4)


func _can_observe() -> bool:
	return _session.link.state == SessionState.Link.State.READY and not _session.mirror.needs_snapshot \
		and _session.link.host_state != "reconnecting"


func _watching() -> bool:
	return _can_observe() and not _session.focused_agent_key.is_empty() \
		and _session.focused_agent_key == _session.desk_agent_key


func _target() -> Array:
	if not _watching():
		return []
	var row: Dictionary = _session.mirror.agents.get(_session.focused_agent_key, {})
	var machine: Dictionary = _session.mirror.machines.get(row.get("machineId"), {})
	var target: Dictionary = row.target if row.get("target") is Dictionary else {}
	# A verified foreground agent can run a TUI without an SDK submit target.
	if row.get("freshness") != "live" or row.get("helper", false) or row.get("parentKey") \
		or not machine.get("drive", false) or not row.get("terminalId") or not row.get("agentKind"):
		return []
	return [row.machineId, row.paneId, row.terminalId, row.agentKind, target.get("binding")]


func _sync_monitor_obscured() -> void:
	if not _session:
		return
	_session.terminal_view.set_monitor_obscured(screen.visible or (seated_panel.visible and seated_panel.is_active()))


func _sync_dismiss() -> void:
	if not _session:
		return
	seated_panel.dismiss_enabled = _watching() and DismissCard.can_dismiss_agent(_session, _session.focused_agent_key)


func open_seated(reduced_motion: bool) -> void:
	_folding_depart = false
	_seated_mode = true
	_sync_dismiss()
	seated_panel.set_yielded(screen.visible)
	seated_panel.open_from_monitor(reduced_motion)
	_sync_monitor_obscured()
	_request_resize(true)


func fold_seated(reduced_motion: bool) -> void:
	discard_blurred_view()
	_seated_mode = false
	seated_panel.clear_hover()
	if seated_panel.is_active():
		seated_panel.fold_to_monitor(reduced_motion)
	_folding_depart = not _session.focused_agent_key.is_empty() and seated_panel.is_folding()
	_release_session()
	_sync_monitor_obscured()


func suspend(active: bool) -> void:
	screen.suspend(active)
	seated_panel.suspend(active)
	_sync_monitor_obscured()


# Arrival, a resume gesture, or returning to an open seated view may request control.
func begin() -> void:
	if not _owner.is_empty() or not _focused or not visible:
		return
	if not _blur_fence.is_empty() and _can_observe():
		# The echo arrives after any grant queued before defocus, but before
		# the new grant. Send begin now rather than wait an extra round trip.
		_session.link.send({"v":1, "type":"heartbeat", "id":_blur_fence})
	var key := _session.desk_agent_key
	if _session.mirror.agents.has(key):
		_session.focus(key)
	if _seated_mode and not key.is_empty() and _session.focused_agent_key == key and not seated_panel.is_active():
		seated_panel.set_yielded(screen.visible)
		seated_panel.open_from_monitor(_session.reduced_motion)
	_identity = _target()
	if _identity.is_empty():
		_hint(READ_ONLY)
		return
	_owner = key
	notice.hide()
	_session.link.send({"v":1, "type":"terminal.begin", "agent_key":key})


func close() -> void:
	_folding_depart = false
	seated_panel.dismiss_enabled = false
	seated_panel.close()
	_release_session()


func _release_session() -> void:
	_resize_timer.stop()
	_last_sent_size = Vector2i.ZERO
	seated_panel.set_requested_grid(Vector2i.ZERO)
	screen.set_requested_grid(Vector2i.ZERO)
	screen.close()
	notice.hide()
	var key := _owner
	if not key.is_empty() and (not _focused or not _blur_fence.is_empty()):
		_blur_serial += 1
		_blur_fence = "desk-blur:%d" % _blur_serial
	_owner = ""
	_id = ""
	_held.clear()
	_cancel_take()
	if not key.is_empty():
		input_started.emit()
	if not key.is_empty() and _session.link.state == SessionState.Link.State.READY:
		_session.link.send({"v":1, "type":"terminal.end", "agent_key":key})


func _active_target_grid() -> Vector2i:
	if not _session:
		return Vector2i.ZERO
	var font_size := _session.comfort.number("terminal_font_size")
	if screen.visible:
		return screen.desired_grid(font_size)
	if seated_panel.is_active():
		return seated_panel.desired_grid(font_size)
	return Vector2i.ZERO


func _can_resize() -> bool:
	return not _owner.is_empty() and not _id.is_empty() \
		and _owner == _session.focused_agent_key and not _target().is_empty()


func _request_resize(immediate := false) -> void:
	if not _can_resize():
		return
	if immediate:
		_flush_resize()
	else:
		_resize_timer.start(RESIZE_DEBOUNCE)


func _flush_resize() -> void:
	_resize_timer.stop()
	if not _can_resize():
		return
	var target := _active_target_grid()
	if target == Vector2i.ZERO:
		return
	if screen.visible:
		screen.set_requested_grid(target)
	elif seated_panel.is_active():
		seated_panel.set_requested_grid(target)
	if target == _last_sent_size:
		return
	_last_sent_size = target
	_session.link.send({"v":1, "type":"terminal.resize", "agent_key":_owner, "cols":target.x, "rows":target.y})


func _on_surface_resized() -> void:
	_request_resize(false)


func _on_comfort_changed() -> void:
	if not _session:
		return
	var next_size := _session.comfort.number("terminal_font_size")
	if next_size == _font_size:
		return
	_font_size = next_size
	seated_panel.refresh()
	screen.refresh()
	_request_resize(true)


func _approval() -> bool:
	var row: Dictionary = _session.mirror.agents[_owner]
	return row.get("pendingPrompt", false) or row.get("attention") == "blocked"


func _can_dictate() -> bool:
	var row: Dictionary = _session.mirror.agents[_owner]
	var caps: Dictionary = row.get("capabilities", {})
	return caps.get("dictate", false) and not _approval()


func _can_speak() -> bool:
	var row: Dictionary = _session.mirror.agents[_owner]
	var caps: Dictionary = row.get("capabilities", {})
	return caps.get("speak", false) and not _approval()


func _validate() -> void:
	if not _restore_key.is_empty() and not _live_desk(_restore_key):
		discard_blurred_view()
	_sync_dismiss()
	var stale_panel := seated_panel.is_active() and (_session.focused_agent_key.is_empty() \
		or _session.link.host_state == "reconnecting" or _session.mirror.needs_snapshot)
	if (screen.visible and not _watching()) or stale_panel \
		or (not _owner.is_empty() and (_owner != _session.focused_agent_key or _identity != _target())):
		close()
		_hint(READ_ONLY)
	elif _take and not _can_dictate():
		_cancel_take()
		_hint("Dictation cancelled. Check the terminal.")


func _receive(frame: Dictionary) -> void:
	if frame.type == "voice.end" and _take and frame.clip_id == _take:
		_take = 0
		mic.finish(true)
		if not frame.error:
			screen.follow()
			seated_panel.follow()
		_hint(str(frame.error) if frame.error else "Inserted   ·   Enter to submit")
		return
	if frame.type == "link.state":
		_validate()
	if frame.type == "heartbeat" and frame.get("id") == _blur_fence:
		_blur_fence = ""
	if not _focused or _owner.is_empty() or frame.get("agent_key") != _owner:
		return
	if frame.type == "desk.terminal.status":
		# A slow observer can show a waiting message before the first grid.
		# Authorization or refusal still arrives separately on terminal.state.
		if not _id.is_empty() or frame.has("next_agent_key"):
			close()
			_hint(READ_ONLY)
	elif frame.type == "terminal.state" and _blur_fence.is_empty():
		_validate()
		if _owner.is_empty():
			return
		if not frame.ready or not frame.input_id or (_id != "" and frame.input_id != _id):
			close()
			_hint(str(frame.message) if frame.message else READ_ONLY)
		elif _id.is_empty():
			_id = frame.input_id
			notice.hide()
			_request_resize(true)


func _scroll(lines: int) -> void:
	if _watching():
		_session.link.send({"v":1, "type":"terminal.scroll", "agent_key":_session.focused_agent_key, "lines":lines})
	else:
		_hint("Terminal unavailable")


func _cancel_take() -> void:
	if not _take:
		return
	_take = 0
	mic.finish(true)
	if _session.link.state == SessionState.Link.State.READY:
		_session.link.send({"v":1, "type":"voice.cancel"})


func _release() -> void:
	_validate()
	if not mic.recording:
		return
	var wav := mic.finish()
	if wav.is_empty():
		_cancel_take()
		_hint("Recording too short")
	else:
		_hint("Transcribing…   ·   Esc cancel")
		_session.link.clip(_take, wav)


func _talk(event: InputEvent) -> bool:
	var key := event as InputEventKey
	var pad := event as InputEventJoypadButton
	var toggle := _session.comfort.enabled("toggle_push_to_talk")
	if not event.is_pressed():
		# Space release can arrive without the modifiers, or after either was released.
		if mic.recording and not toggle and ((key and _button == -1 and key.keycode in [KEY_SPACE, KEY_CTRL, KEY_SHIFT]) \
			or (pad and pad.button_index == _button)):
			_release()
			return true
		return false
	var shoulder := pad and pad.button_index == JOY_BUTTON_RIGHT_SHOULDER and _session.comfort.enabled("gamepad")
	if not shoulder and not event.is_action_pressed("push_to_talk", true, true):
		return false
	if event.is_echo():
		return true
	if mic.recording and toggle:
		_release()
	elif _id.is_empty():
		_hint("Dictation unavailable")
	elif not _take:
		if not _can_dictate():
			_hint("Dictation unavailable")
			return true
		notice.hide()
		input_started.emit()
		if _id.is_empty():
			return true
		_button = pad.button_index if pad else -1
		mic.start()
		if mic.recording:
			seated_panel.clear_hover()
			screen.clear_hover()
			_serial += 1
			_take = _serial
			_session.link.send({"v":1, "type":"voice.begin", "clip_id":_take, "agent_key":_owner, "input_id":_id})
	return true


func _live_desk(key: String) -> bool:
	var row: Dictionary = _session.mirror.agents.get(key, {})
	return _can_observe() and key == _session.desk_agent_key and row.get("freshness") == "live"


func discard_blurred_view() -> void:
	_restore_key = ""
	_restore_fullscreen = false


func _remember_blurred_view() -> void:
	# Session calls this before it detaches and the focus change closes the view.
	if not _focused:
		return
	_focused = false
	if visible and _seated_mode and (seated_panel.is_active() or screen.visible) \
		and _watching() and (not _can_restore.is_valid() or _can_restore.call()):
		_restore_key = _session.desk_agent_key
		_restore_fullscreen = screen.visible
	_cancel_take()


func _restore_blurred_view() -> void:
	var key := _restore_key
	var fullscreen := _restore_fullscreen
	discard_blurred_view()
	if key.is_empty() or not visible or not _live_desk(key) \
		or (_can_restore.is_valid() and not _can_restore.call()):
		return
	_session.focus(key)
	if not _watching():
		return
	if fullscreen:
		screen.toggle()
	open_seated(true)
	if not _target().is_empty():
		begin()


func _notification(what: int) -> void:
	if not _session:
		return
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT]:
		_remember_blurred_view()
		close()
	elif what in [NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_WM_WINDOW_FOCUS_IN]:
		_focused = true
		_restore_blurred_view()


func handle(event: InputEvent) -> bool:
	if event is InputEventMouseMotion:
		if _focused and visible and _take == 0:
			var pos := (event as InputEventMouseMotion).position
			if screen.visible:
				screen.track_hover(pos)
			elif seated_panel.visible and seated_panel.is_active():
				seated_panel.track_hover(pos)
		return not _focused or not visible or _take != 0
	_validate()
	if not _focused or not visible or _talk(event):
		return true
	if _take:
		if event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out"):
			_cancel_take()
			_hint("Dictation cancelled")
		elif not mic.recording and event.is_pressed():
			_hint("Transcribing. Key not sent.   ·   Esc cancel")
		return true
	if screen.visible and (event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out")):
		seated_panel.set_yielded(false)
		screen.toggle()
		notice.hide()
		_request_resize(false)
		return true
	var wheel := event as InputEventMouseButton
	if wheel and wheel.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] \
		and not wheel.ctrl_pressed and not wheel.shift_pressed \
		and not _id.is_empty() \
		and (_session.terminal_view.mouse_tracking or _session.terminal_view.alternate_screen):
		if wheel.pressed:
			var direction := 1 if wheel.button_index == MOUSE_BUTTON_WHEEL_UP else -1
			var cell := Vector2i.ZERO
			if screen.visible:
				cell = screen.cell_at(wheel.position)
			elif seated_panel.visible and seated_panel.is_active():
				cell = seated_panel.cell_at(wheel.position)
			var delta := direction if _session.terminal_view.mouse_tracking else 3 * direction
			_session.link.send({"v":1, "type":"terminal.wheel", "agent_key":_owner, "input_id":_id,
				"delta":delta, "col":cell.x, "row":cell.y,
				"shift":wheel.shift_pressed, "ctrl":wheel.ctrl_pressed, "alt":wheel.alt_pressed})
		return true
	if screen.visible:
		if screen.handle(event):
			return true
	elif seated_panel.visible and seated_panel.is_active():
		if seated_panel.handle(event):
			return true
	elif screen.handle(event):
		return true
	var click := event as InputEventMouseButton
	if click and click.pressed and click.button_index == MOUSE_BUTTON_LEFT and not screen.visible:
		if seated_panel.visible and seated_panel.is_active():
			if seated_panel.contains_point(click.position):
				if _owner.is_empty():
					begin()
			else:
				stand_requested.emit()
			return true
		if _owner.is_empty() and _session.terminal_view.hits_monitor(click.position):
			begin()
			return true
	if event is InputEventJoypadButton and event.is_action_pressed("activate"):
		if _id.is_empty():
			begin()
		else:
			_send("Enter", "", InputEventKey.new())
		return true
	if not event is InputEventKey:
		return false
	var key := event as InputEventKey
	var code := key.keycode
	if code in [KEY_ESCAPE, KEY_F7]:
		return false
	if not key.pressed:
		_held.erase(code)
		return true
	if key.meta_pressed or code in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META] or (code == KEY_SPACE and key.alt_pressed):
		return true
	if code == KEY_F11:
		if not screen.visible and not _watching():
			_hint("Terminal unavailable")
		elif not key.echo:
			screen.toggle()
			seated_panel.set_yielded(screen.visible)
			_request_resize(false)
		return true
	if _id.is_empty():
		if _owner.is_empty() and not key.echo and not key.get_modifiers_mask() and (code in [KEY_ENTER, KEY_KP_ENTER] or key.is_action("activate")):
			begin()
		elif not key.echo and not notice.visible:
			_hint("Key not sent")
		return true
	# An auto-repeat must belong to this grant, never to the sit/resume key.
	if key.echo and (not _held.has(code) or code in [KEY_ENTER, KEY_KP_ENTER]):
		return true
	_held[code] = true
	var name: String = NAMED.get(code, "")
	var text := ""
	if name.is_empty():
		if key.alt_pressed or key.ctrl_pressed:
			var physical := key.physical_keycode if key.physical_keycode else code
			if physical >= 32 and physical <= 126:
				name = String.chr(physical).to_lower()
		elif key.unicode >= 32 and (key.unicode < 127 or key.unicode >= 160):
			text = String.chr(key.unicode)
	if name.is_empty() and text.is_empty():
		_hint("Unsupported key. Not sent.")
	else:
		_send(name, text, key)
	return true


func _send(name: String, text: String, key: InputEventKey) -> void:
	input_started.emit()
	if _id.is_empty():
		return
	screen.follow()
	seated_panel.follow()
	var submit := name == "Enter" and not key.get_modifiers_mask()
	if submit:
		notice.hide()
	var speak := submit and _can_speak() and _session.comfort.enabled("speak_replies")
	if speak:
		submitted.emit(_owner, _id)
	_session.link.send({"v":1, "type":"terminal.key", "agent_key":_owner, "input_id":_id,
		"key":name, "text":text, "shift":key.shift_pressed, "ctrl":key.ctrl_pressed,
		"alt":key.alt_pressed, "speak":speak})


func _exit_tree() -> void:
	close()
