extends "card_surface.gd"

signal conversation(active: bool)

const SessionState = preload("res://core/session.gd")
var speaker := preload("res://core/voice/speaker.gd").new()
var _session: SessionState
var _key := ""
var _receipt := ""
var _grant := ""
var _voice := ""
var _stamp := ""
var _more := false
var _can_interrupt := false
var _attention := ""
var _paused := false
var turn_paused := false
static var _serial := 0
var _framed := false
var _shown := -1
var _elapsed := 0.0


func setup(session: SessionState, seat: Node3D) -> void:
	_session = session
	hide()
	build_surface()
	stop_button.pressed.connect(interrupt)
	notice.max_lines_visible = 2
	add_child(speaker)
	speaker.mount(seat)
	session.link.pcm.connect(speaker.chunk)
	session.link.received.connect(_receive)
	session.link.state_changed.connect(_validate)
	session.input_focus_changed.connect(func(_active: bool) -> void: _validate())
	session.focus_changed.connect(func(_key_now: String) -> void: _validate())
	session.mirror.changed.connect(_validate)
	session.comfort.changed.connect(_validate)


func pause(active: bool) -> void:
	_paused = active
	_validate()


func seat_grant(key: String, grant: String) -> void:
	_disarm()
	_key = key
	_grant = grant
	_voice = ""
	var row: Dictionary = _session.mirror.agents.get(key, {})
	_stamp = str(row.get("previewStamp", ""))
	_validate()


func _validate() -> void:
	var row: Dictionary = _session.mirror.agents.get(_key, {})
	var caps: Dictionary = row.get("capabilities", {})
	var attention := str(row.get("attention", ""))
	if attention == "working" and _attention != "working":
		if visible:
			_clear_audio()
		_can_interrupt = true
	_attention = attention
	if _grant.is_empty() or not _session.speech_supported() \
		or _session.focused_agent_key != _key or row.get("freshness") != "live" or str(row.get("previewStamp", "")) != _stamp \
		or row.get("pendingPrompt", false) or attention == "blocked" \
		or not caps.get("speak", false) or not _session.comfort.enabled("speak_replies") \
		or _session.comfort.number("voice") == 0 or _session.comfort.number("master") == 0:
		_disarm()
	elif _paused or not _session.has_input_focus:
		_disarm(attention == "working" and (_can_interrupt or turn_paused))
	elif _receipt.is_empty() or not _voice in _session.comfort.favorites:
		if not _voice in _session.comfort.favorites:
			_voice = _session.comfort.agent_voice(_key, row)
		_listen()


func _listen() -> void:
	_clear_audio()
	_can_interrupt = turn_paused
	turn_paused = false
	_serial += 1
	_receipt = "seat-%d" % _serial
	_session.link.send({"v":1, "type":"speech.listen", "agent_key":_key, "input_id":_grant,
		"voice":_voice, "confirm_id":_receipt})


func _receive(frame: Dictionary) -> void:
	if frame.type == "link.state":
		_validate()
	elif frame.type == "voice.reply.text" and not _receipt.is_empty() and frame.agent_key == _key and frame.get("confirm_id") == _receipt:
		_more = frame.get("more", false) and str(frame.get("error", "")).is_empty()
		_can_interrupt = true
		speaker.sentence(frame)
		show()


func _frame(active: bool) -> void:
	if _framed != active:
		_framed = active
		conversation.emit(active)


func _clear_audio() -> void:
	speaker.interrupt()
	_can_interrupt = false
	_more = false
	_hide_sentence()


func _disarm(pause_turn := false) -> void:
	if _receipt.is_empty() and (not turn_paused or pause_turn):
		return
	turn_paused = pause_turn
	_receipt = ""
	_clear_audio()
	if _session.link.state == SessionState.Link.State.READY:
		_session.link.send({"v":1, "type":"speech.stop", "agent_key":_key, "pause":turn_paused})


func _hide_sentence() -> void:
	hide()
	_frame(false)
	notice.text = ""
	title.text = ""
	_shown = -1


func interrupt(explicit := false) -> void:
	# A follow-up during work still belongs to this turn. Once done, rotate
	# even before playback starts so queued packets cannot restart speech.
	if not explicit and _attention == "working" and not visible:
		return
	if not _receipt.is_empty() and _can_interrupt:
		_listen()


func handle(event: InputEvent) -> bool:
	if not visible:
		return false
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out"):
		interrupt()
		return true
	if event is InputEventMouse and inside(event as InputEventMouse):
		forward(event)
		return true
	return false


func _process(delta: float) -> void:
	if not visible:
		return
	if speaker.queue.is_empty():
		if not _more:
			_hide_sentence()
		return
	var item := speaker.queue[0]
	var dirty := false
	if _shown != item.id:
		_shown = item.id
		_elapsed = 0
		notice.lines_skipped = 0
		notice.text = item.text
		dirty = true
	_elapsed += delta
	var font := _session.comfort.number("caption_size")
	if _theme.default_font_size != font + 3:
		_theme.default_font_size = font + 3
		dirty = true
	var target_size := Vector2i(910, 58 + 5 * font)
	if _view.size != target_size:
		_view.size = target_size
		dirty = true
	var row: Dictionary = _session.mirror.agents.get(_key, {})
	var next_title := str(row.get("label", "Reply"))
	if not item.error.is_empty():
		next_title += "   /   " + item.error
	elif item.data.is_empty() and not item.final:
		next_title += "   /   Warming voice"
	if title.text != next_title:
		title.text = next_title
		dirty = true
	var progress := float(item.cursor) / maxi(1, item.data.size()) if item.final and not item.data.is_empty() else _elapsed * 15 / maxi(1, item.text.length())
	var pages := ceili(notice.get_line_count() / 2.0)
	var skipped := 2 * clampi(floori(progress * pages), 0, maxi(0, pages - 1))
	if notice.lines_skipped != skipped:
		notice.lines_skipped = skipped
		dirty = true
	if dirty:
		_request_paint()
	if not item.data.is_empty():
		_frame(true)
	super(delta)
