extends "card_surface.gd"

signal conversation(active: bool)

const SessionState = preload("res://core/session.gd")
var speaker := preload("res://core/voice/speaker.gd").new()
var _session: SessionState
var _key := ""
var _receipt := ""
var _target: Dictionary = {}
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
	session.input_focus_changed.connect(func(active: bool) -> void:
		if not active:
			interrupt())
	session.focus_changed.connect(func(_key_now: String) -> void: _validate())
	session.mirror.changed.connect(_validate)
	session.comfort.changed.connect(_validate)


# Only a local plain Enter arms playback for the active input grant.
func accept(key: String, receipt: String) -> void:
	_clear()
	_key = key
	_receipt = receipt
	var row: Dictionary = _session.mirror.agents.get(key, {})
	if row.get("target") is Dictionary:
		_target = row.target
	_validate()


func _validate() -> void:
	if _receipt.is_empty():
		return
	var row: Dictionary = _session.mirror.agents.get(_key, {})
	var caps: Dictionary = row.get("capabilities", {})
	if _session.link.state != SessionState.Link.State.READY or _session.focused_agent_key != _key \
		or row.get("freshness") != "live" or row.get("helper", false) or _session.mirror.needs_snapshot \
		or _target.is_empty() or row.get("target") != _target:
		_clear()
	elif row.get("pendingPrompt", false) or row.get("attention") == "blocked" \
		or not caps.get("speak", false) or not _session.comfort.enabled("speak_replies"):
		interrupt()


func _receive(frame: Dictionary) -> void:
	if _receipt.is_empty():
		return
	if frame.type == "desk.terminal.status" and frame.has("next_agent_key"):
		_clear()
	elif frame.type == "voice.reply.text" and frame.agent_key == _key and frame.get("confirm_id") == _receipt:
		speaker.sentence(frame)
		show()


func _frame(active: bool) -> void:
	if _framed != active:
		_framed = active
		conversation.emit(active)


func _clear() -> void:
	if not _receipt.is_empty():
		speaker.interrupt()
	_receipt = ""
	_target = {}
	_key = ""
	_hide_sentence()


func _hide_sentence() -> void:
	hide()
	_frame(false)
	notice.text = ""
	title.text = ""
	_shown = -1


func interrupt() -> void:
	if not _receipt.is_empty() and _session.link.state == SessionState.Link.State.READY:
		_session.link.send({"v":1, "type":"speech.stop", "agent_key":_key})
	_clear()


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
	_frame(_session.comfort.enabled("conversation_view") and not item.data.is_empty())
	super(delta)
