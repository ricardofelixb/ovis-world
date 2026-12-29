extends CanvasLayer

signal input_started
signal stand_requested
signal dismiss_requested
signal file_requested(path: String, line: int)

const SessionState = preload("res://core/session.gd")
const DismissCard = preload("res://core/interaction/dismiss_card.gd")
const NAMED := {KEY_ENTER:"Enter", KEY_KP_ENTER:"Enter", KEY_TAB:"Tab", KEY_BACKSPACE:"Backspace",
	KEY_ESCAPE:"Escape", KEY_DELETE:"Delete", KEY_INSERT:"Insert", KEY_HOME:"Home", KEY_END:"End", KEY_LEFT:"Left",
	KEY_RIGHT:"Right", KEY_UP:"Up", KEY_DOWN:"Down", KEY_PAGEUP:"PageUp", KEY_PAGEDOWN:"PageDown"}
const READ_ONLY := "Terminal is read-only"
const RESIZE_DEBOUNCE := 0.1
# Matches the terminal.key text limit in contracts/ipc/v1/message.schema.json.
const PASTE_LIMIT := 32768
const Fullscreen = preload("fullscreen.gd")
var mic := preload("res://core/voice/mic.gd").new()
var notice := Label.new()
var _glyph := Label.new()
var seated_panel := preload("seated_panel.gd").new()
var screen := preload("fullscreen.gd").new()
var _timer := Timer.new()
var _resize_timer := Timer.new()
var _session: SessionState
var _owner := ""
var _identity: Array = []
var _id := ""
var _held := {}
var _take := 0
# Only an explicit hold can earn a separate submit action. The grant and
# target are owned by this node; closing either also clears this state.
enum Dictation { NONE, RECORDING, INSERTING, INSERTED }
var dictation := Dictation.NONE
var _image := 0
var _button := -1
var _seated_mode := false
var _folding_depart := false
var _font_size := 16
var _last_sent_size := Vector2i.ZERO
# Tests swap these so they never touch the host clipboard.
var clipboard_get := func() -> String: return DisplayServer.clipboard_get()
var clipboard_has_image := func() -> bool: return DisplayServer.clipboard_has_image()
var clipboard_get_image := func() -> Image: return DisplayServer.clipboard_get_image()
var clipboard_set := func(text: String) -> void: DisplayServer.clipboard_set(text)


func setup(session: SessionState) -> void:
	_session = session
	_font_size = _session.comfort.number("terminal_font_size")
	add_child(seated_panel)
	seated_panel.scroll.connect(_scroll)
	seated_panel.selection_finished.connect(_copy.bind(true))
	seated_panel.dismiss_requested.connect(dismiss_requested.emit)
	seated_panel.file_requested.connect(file_requested.emit)
	seated_panel.visibility_changed.connect(_sync_monitor_obscured)
	seated_panel.resized.connect(_on_surface_resized)
	seated_panel.setup(_session.terminal_view, _session.comfort.number("caption_size"))
	add_child(screen)
	screen.scroll.connect(_scroll)
	screen.selection_finished.connect(_copy.bind(true))
	screen.file_requested.connect(file_requested.emit)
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
	add_child(_glyph)
	_glyph.text = _listening_label()
	_glyph.modulate = notice.modulate
	_glyph.add_theme_constant_override("outline_size", 6)
	_glyph.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_glyph.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_glyph.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(mic)
	mic.setup(_glyph)
	mic.limit_reached.connect(_limit_reached)
	mic.countdown_changed.connect(_on_countdown_changed)
	visibility_changed.connect(func() -> void:
		if not visible:
			close())
	session.input_focus_changed.connect(_input_focus_changed)
	session.focus_changed.connect(_on_focus_changed)
	session.link.received.connect(_receive)
	session.link.state_changed.connect(_validate)
	session.mirror.changed.connect(_validate)
	session.comfort.changed.connect(_on_comfort_changed)


func _on_focus_changed(key: String) -> void:
	if key.is_empty() and _folding_depart:
		_folding_depart = false
		return
	_folding_depart = false
	if _session.desk_agent_key.is_empty():
		_seated_mode = false
	close()


func _hint(text: String) -> void:
	notice.add_theme_font_size_override("font_size", _session.comfort.number("caption_size"))
	notice.text = text
	notice.show()
	_timer.start(4)


func _watching() -> bool:
	return _session.link.state == SessionState.Link.State.READY and not _session.mirror.needs_snapshot \
		and _session.link.host_state != "reconnecting" and not _session.focused_agent_key.is_empty() \
		and _session.focused_agent_key == _session.desk_agent_key


func _target() -> Array:
	if not _watching():
		return []
	var row: Dictionary = _session.mirror.agents.get(_session.focused_agent_key, {})
	var machine: Dictionary = _session.mirror.machines.get(row.get("machineId"), {})
	var target: Dictionary = row.target if row.get("target") is Dictionary else {}
	# A verified foreground agent can run a TUI without an SDK submit target.
	if row.get("freshness") != "live" or _session.is_agent_hidden(row) \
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
	seated_panel.set_resize_pending_grant(not _owner.is_empty() and _id.is_empty())
	_sync_monitor_obscured()
	_request_resize(true)


func fold_seated(reduced_motion: bool) -> void:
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


# Only the arrival action and a fresh resume gesture may request control.
func begin() -> void:
	if not _owner.is_empty() or not _session.has_input_focus or not visible:
		return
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
	seated_panel.set_resize_pending_grant(_id.is_empty())
	var request := {"v":1, "type":"terminal.begin", "agent_key":key}
	var grid := _active_target_grid()
	if grid != Vector2i.ZERO:
		request["cols"] = grid.x
		request["rows"] = grid.y
	_session.link.send(request)
	# Keep the immediate resize for the Ovis path; hc starts at the requested size.
	_request_resize(true)


func close() -> void:
	_folding_depart = false
	seated_panel.dismiss_enabled = false
	seated_panel.close()
	_release_session()


func _release_session() -> void:
	_resize_timer.stop()
	_last_sent_size = Vector2i.ZERO
	seated_panel.set_resize_pending_grant(false)
	seated_panel.set_requested_grid(Vector2i.ZERO)
	screen.set_requested_grid(Vector2i.ZERO)
	screen.close()
	notice.hide()
	var key := _owner
	_owner = ""
	_id = ""
	_held.clear()
	_cancel_image()
	_cancel_take()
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
	return not _owner.is_empty() and _owner == _session.focused_agent_key and not _target().is_empty()


func _request_resize(immediate := false) -> void:
	if not _can_resize():
		return
	# The wire resize is debounced; the overlay pitch is not.
	var target := _active_target_grid()
	if screen.visible:
		screen.set_requested_grid(target)
	elif seated_panel.is_active():
		seated_panel.set_requested_grid(target)
	if immediate:
		_flush_resize()
	else:
		_resize_timer.start(RESIZE_DEBOUNCE)


func _flush_resize() -> void:
	_resize_timer.stop()
	if not _can_resize():
		return
	var target := _active_target_grid()
	if target == Vector2i.ZERO or target == _last_sent_size:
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


func _validate() -> void:
	_sync_dismiss()
	var stale_panel := seated_panel.is_active() and (_session.focused_agent_key.is_empty() \
		or _session.link.host_state == "reconnecting" or _session.mirror.needs_snapshot)
	if (screen.visible and not _watching()) or stale_panel \
		or (not _owner.is_empty() and (_owner != _session.focused_agent_key or _identity != _target())):
		close()
		_hint(READ_ONLY)
	elif (dictation != Dictation.NONE and not can_dictate(_owner)) or (_take and not _can_dictate()):
		_cancel_take()
		_hint("Dictation cancelled. Check the terminal.")


func _receive(frame: Dictionary) -> void:
	if frame.type == "image.end" and _image and frame.clip_id == _image:
		_image = 0
		_hint(str(frame.error) if frame.error else "Image pasted")
		return
	if frame.type == "voice.end" and _take and frame.clip_id == _take:
		if dictation != Dictation.NONE:
			if dictation != Dictation.INSERTING or not can_dictate(_owner):
				_cancel_take()
				return
			dictation = Dictation.NONE if frame.error else Dictation.INSERTED
		_take = 0
		mic.finish(true)
		if not frame.error:
			screen.follow()
			seated_panel.follow()
		_hint(str(frame.error) if frame.error else "Inserted   ·   Enter to submit")
		return
	if frame.type == "link.state":
		_validate()
	# A retained grant can still be revoked or replaced while the window is away.
	if _owner.is_empty() or frame.get("agent_key") != _owner:
		return
	if frame.type == "desk.terminal.status":
		# A slow observer can show a waiting message before the first grid.
		# Authorization or refusal still arrives separately on terminal.state.
		if not _id.is_empty() or frame.has("next_agent_key"):
			close()
			_hint(READ_ONLY)
	elif frame.type == "terminal.state":
		_validate()
		if _owner.is_empty():
			return
		if not frame.ready or not frame.input_id or (_id != "" and frame.input_id != _id):
			close()
			_hint(str(frame.message) if frame.message else READ_ONLY)
		elif _id.is_empty():
			_held.clear()
			_id = frame.input_id
			notice.hide()
			seated_panel.set_resize_pending_grant(false)
			_request_resize(true)


func _scroll(lines: int) -> void:
	if not _session.has_input_focus:
		return
	if _watching():
		_session.link.send({"v":1, "type":"terminal.scroll", "agent_key":_session.focused_agent_key, "lines":lines})
	else:
		_hint("Terminal unavailable")


func _cancel_take() -> void:
	dictation = Dictation.NONE
	if not _take:
		return
	_take = 0
	_button = -1
	mic.finish(true)
	if _session.link.state == SessionState.Link.State.READY:
		_session.link.send({"v":1, "type":"voice.cancel"})


func _listening_label(seconds_left := 0) -> String:
	return "●  Listening · %ds left   ·   Esc cancel" % seconds_left if seconds_left > 0 else "●  Listening   ·   Esc cancel"


func _on_countdown_changed(seconds_left: int) -> void:
	if mic.recording:
		_glyph.text = _listening_label(seconds_left)


func can_dictate(key: String) -> bool:
	return not _id.is_empty() and key == _owner and key == _session.focused_agent_key and _session.has_input_focus \
		and visible and not _image and _session.link.host_state == "connected" and _identity == _target() and _can_dictate()


func begin_dictation(key: String) -> bool:
	if _take or dictation != Dictation.NONE or not can_dictate(key):
		return false
	_begin_take(-1, true)
	return dictation == Dictation.RECORDING


func cancel_dictation() -> void:
	if dictation != Dictation.NONE:
		_cancel_take()
		notice.hide()


func insert_dictation() -> void:
	if dictation != Dictation.RECORDING:
		return
	if not mic.recording or mic.expired() or not can_dictate(_owner):
		cancel_dictation()
		return
	_release()


func submit_dictation(key: String) -> bool:
	if dictation != Dictation.INSERTED or not can_dictate(key):
		return false
	if not _start_input() or dictation != Dictation.INSERTED or not can_dictate(key):
		return false
	dictation = Dictation.NONE
	notice.hide()
	_key_frame("Enter", "", false)
	return true


func _limit_reached() -> void:
	if dictation == Dictation.RECORDING:
		cancel_dictation()
	else:
		_release()


func _release() -> void:
	if not _session.has_input_focus:
		_cancel_take()
		return
	_validate()
	if not mic.recording:
		return
	var take := _take
	var wav := mic.finish()
	if not take or take != _take:
		return
	if wav.is_empty():
		_cancel_take()
		_hint("Recording too short")
	else:
		if dictation == Dictation.RECORDING:
			dictation = Dictation.INSERTING
		_hint("Transcribing…   ·   Esc cancel")
		_session.link.clip(_take, wav)


func _talk(event: InputEvent) -> bool:
	if dictation in [Dictation.RECORDING, Dictation.INSERTING]:
		return false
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
		_begin_take(pad.button_index if pad else -1, false)
	return true


func _begin_take(button: int, explicit: bool) -> void:
	dictation = Dictation.NONE
	notice.hide()
	var grant := _id
	input_started.emit()
	if _id.is_empty() or (explicit and (_id != grant or not can_dictate(_owner))):
		return
	_button = button
	_glyph.text = _listening_label()
	mic.start()
	if mic.recording:
		seated_panel.clear_hover()
		screen.clear_hover()
		_take = SessionState.Link.next_clip()
		if explicit:
			dictation = Dictation.RECORDING
		_session.link.send({"v":1, "type":"voice.begin", "clip_id":_take, "agent_key":_owner, "input_id":_id})


func _cancel_image() -> void:
	if not _image:
		return
	var id := _image
	_image = 0
	notice.hide()
	if _session.link.state == SessionState.Link.State.READY:
		_session.link.send({"v":1, "type":"image.cancel", "clip_id":id})


func clear_input() -> void:
	_held.clear()
	_cancel_image()
	if _take or dictation != Dictation.NONE:
		_cancel_take()
		notice.hide()
	seated_panel.clear_hover()
	screen.clear_hover()


func _input_focus_changed(active: bool) -> void:
	if active:
		return
	clear_input()
	if seated_panel.is_folding():
		seated_panel.close()


# The 2D surface showing the terminal, or null when only the monitor does.
func _surface() -> Fullscreen:
	if screen.visible:
		return screen
	if seated_panel.visible and seated_panel.is_active():
		return seated_panel
	return null


func _clear_selection() -> void:
	screen.clear_selection()
	seated_panel.clear_selection()


func _copy(silent := false) -> void:
	var surface := _surface()
	var text := surface.selected_text() if surface else ""
	var blank := text.strip_edges().is_empty()
	if not blank:
		clipboard_set.call(text)
	if not silent:
		_hint("Nothing selected" if blank else "Copied")


static func paste_text(text: String) -> String:
	return text.replace("\r\n", "\n").replace("\r", "\n").replace("\t", "    ")


# Why the pasted text breaks the terminal.key text rules, or "".
static func paste_error(text: String) -> String:
	if text.is_empty():
		return "Clipboard empty"
	if text.to_utf8_buffer().size() > PASTE_LIMIT:
		return "Clipboard too long"
	for i in text.length():
		var code := text.unicode_at(i)
		if code != 10 and (code < 32 or (code >= 127 and code < 160) or code in [0x2028, 0x2029] \
				or (code >= 0xD800 and code < 0xE000)):
			return "Cannot paste control characters"
	return ""


func _start_input() -> bool:
	var grant := _id
	input_started.emit()
	if _id.is_empty() or _id != grant or not _session.has_input_focus:
		return false
	_clear_selection()
	screen.follow()
	seated_panel.follow()
	return true


func _paste_image() -> void:
	var image: Image = clipboard_get_image.call()
	if not image or image.is_empty():
		_hint("Clipboard empty")
		return
	var png := image.save_png_to_buffer()
	if png.is_empty():
		_hint("Image paste failed")
		return
	if png.size() > 16 * 1024 * 1024:
		_hint("Image too large")
		return
	if not _start_input():
		return
	_image = SessionState.Link.next_clip()
	_hint("Uploading image...")
	_session.link.send({"v":1, "type":"image.begin", "clip_id":_image, "agent_key":_owner, "input_id":_id})
	if _image:
		_session.link.image_paste(_image, png)


func _paste() -> void:
	if _id.is_empty():
		_hint("Paste not sent")
		return
	var text := paste_text(str(clipboard_get.call()))
	if text.is_empty() and clipboard_has_image.call():
		_paste_image()
		return
	var error := paste_error(text)
	if not error.is_empty():
		_hint(error)
		return
	if not _start_input():
		return
	# Shift+Enter starts a new line in agent TUIs; a bare Enter would submit.
	var lines := text.split("\n")
	for i in lines.size():
		if i > 0:
			_key_frame("Enter", "", true)
		if not lines[i].is_empty():
			_key_frame("", lines[i], false)


func handle(event: InputEvent) -> bool:
	if not _session.has_input_focus or not visible:
		return true
	if event is InputEventMouseMotion:
		var surface := _surface()
		if _take == 0 and surface:
			surface.handle(event)
		return _take != 0
	_validate()
	var key := event as InputEventKey
	if key:
		# Never let a held key cross blur or grant boundaries, even for local scrolling.
		if key.echo and not _held.has(key.keycode):
			return true
		if not key.pressed:
			_held.erase(key.keycode)
		if key.is_action_pressed("stand_up", true, true):
			if not key.echo:
				stand_requested.emit()
			return true
	if _image:
		if event.is_pressed() and not event.is_echo():
			_hint("Uploading image...")
		return true
	if _talk(event):
		return true
	if _take:
		if event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out"):
			_cancel_take()
			_hint("Dictation cancelled")
		elif not mic.recording and event.is_pressed():
			_hint("Transcribing. Key not sent.   ·   Esc cancel")
		return true
	# Before key encoding, so these never reach the PTY as Ctrl+C or Ctrl+V.
	var copy := event.is_action("terminal_copy", true)
	if copy or event.is_action("terminal_paste", true) or event.is_action("ui_paste", true):
		if event.is_pressed() and not event.is_echo():
			if copy:
				_copy()
			else:
				_paste()
		return true
	if screen.visible and not key and (event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out")):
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
	var display := _surface() if _surface() else screen
	if display.handle(event):
		if key and key.pressed and not key.echo:
			_held[key.keycode] = false # Local navigation may repeat, but must not turn into PTY input.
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
	if not key:
		return false
	var code := key.keycode
	if code == KEY_F7:
		return false
	if not key.pressed:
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
	if key.echo and (_held.get(code) != true or code in [KEY_ENTER, KEY_KP_ENTER, KEY_ESCAPE]):
		return true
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
		_held[code] = true
		_send(name, text, key)
	return true


func _send(name: String, text: String, key: InputEventKey) -> void:
	if not _start_input():
		return
	var submit := name == "Enter" and not key.get_modifiers_mask()
	if submit:
		notice.hide()
	_key_frame(name, text, key.shift_pressed, key.ctrl_pressed, key.alt_pressed)


func _key_frame(name: String, text: String, shift: bool, ctrl := false, alt := false) -> void:
	dictation = Dictation.NONE
	_session.link.send({"v":1, "type":"terminal.key", "agent_key":_owner, "input_id":_id,
		"key":name, "text":text, "shift":shift, "ctrl":ctrl, "alt":alt})


func _exit_tree() -> void:
	if _session:
		if _session.input_focus_changed.is_connected(_input_focus_changed):
			_session.input_focus_changed.disconnect(_input_focus_changed)
		if _session.focus_changed.is_connected(_on_focus_changed):
			_session.focus_changed.disconnect(_on_focus_changed)
		if _session.link.received.is_connected(_receive):
			_session.link.received.disconnect(_receive)
		if _session.link.state_changed.is_connected(_validate):
			_session.link.state_changed.disconnect(_validate)
		if _session.mirror.changed.is_connected(_validate):
			_session.mirror.changed.disconnect(_validate)
		if _session.comfort.changed.is_connected(_on_comfort_changed):
			_session.comfort.changed.disconnect(_on_comfort_changed)
	close()
