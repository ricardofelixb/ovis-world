extends CanvasLayer

## A file from an agent's PC, large over its terminal. The frame knows no file types.
## Each script in RENDERERS is a Control that shows one kind of file:
##   static takes(info: Dictionary) -> bool: whether it shows a file of this `kind` and `mime`.
##   static decode(bytes: PackedByteArray) -> Dictionary: runs on a worker thread and returns
##     `content`, with a `note` for the frame if only part of it is shown,
##     or an `error`: "unsupported" or a key of REASONS.
##   present(content, file_name: String, line: int) -> void: shows what decode returned, in the space
##     it is given. `line` is the one named after the path, or 0.
##   key_input(event: InputEvent) -> void: optional. Gets the keys while the file shows.
## When several take one file, the first shows it and a button goes round them. Those also need:
##   static label() -> String: the button's word for this view.
##   static shows_lines() -> bool: whether it can go to `line`. A file asked for at a line opens in one that can.

const SessionState = preload("res://core/session.gd")
const View = preload("res://core/terminal/terminal_view.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const RENDERERS: Array[GDScript] = [preload("image_renderer.gd"), preload("markdown_renderer.gd"),
	preload("text_renderer.gd")]
const COVER := Vector2(0.9, 0.88)
const HEADER := 16 # Bytes before the contents in each packet.
const TIMEOUT := 25.0 # The companion gives up on each step first.
const NO_PREVIEW := "No preview for this type yet"
const REASONS := {
	"not_found":"File not found",
	"denied":"Access refused",
	"too_large":"This file is too large to show",
	"offline":"%s is offline",
	"timeout":"This took too long",
	"failed":"Could not open this file",
}


class Job extends RefCounted:
	var renderer: GDScript
	var bytes: PackedByteArray
	var result := {}
	var task := -1


var _session: SessionState
var _binder: Binder
var _agent_key := ""
var _stamp: Array = []
var _line := 0 # The line named after the path, for a renderer that can show it.
var _choices: Array[Button] = [] # The files that share the name asked for.
var _stream := 0
var _asking := false # The companion still has something to send.
var _seq := 0
var _bytes := PackedByteArray()
var _file := PackedByteArray() # The whole file once read, for another renderer to show.
var _renderers: Array[GDScript] = [] # Those that take the file.
var _renderer: GDScript # The one chosen.
var _view: Control # The renderer showing the file.
var _job: Job # The decode to show. Older ones are dropped.
var _jobs: Array[Job] = []
var _about := "" # The file's size and PC.
var _timeout := Timer.new()
var _panel := PanelContainer.new()
var _name := Label.new()
var _folder := Label.new()
var _facts := Label.new()
var _close := Button.new()
var _switch := Button.new()
var _content := Control.new()
var _status := VBoxContainer.new()
var _message := Label.new()
var _type := Label.new()


func setup(session: SessionState, binder: Binder) -> void:
	_session = session
	_binder = binder
	layer = 4
	hide()
	set_process(false)
	_build()
	_session.link.received.connect(_received)
	_session.link.file_chunk.connect(_append)
	_session.link.state_changed.connect(revalidate)
	_session.mirror.changed.connect(revalidate)
	_session.focus_changed.connect(_on_focus_changed)
	_binder.changed.connect(revalidate)
	_session.comfort.changed.connect(_resize)
	get_viewport().size_changed.connect(_resize)


func _on_focus_changed(_key: String) -> void:
	revalidate()


## Asks for a file named in the focused agent's terminal. Only a click may call this.
func open(agent_key: String, path: String, line := 0) -> void:
	close()
	_agent_key = agent_key
	_line = line
	_stamp = _identity()
	if _stamp.is_empty():
		return
	_stream = SessionState.Link.next_clip()
	_seq = 0
	_describe(path, path.get_file())
	_say("Loading…")
	_resize()
	show()
	_asking = true
	_timeout.start(TIMEOUT)
	_session.link.send({"v":1, "type":"file.open", "stream_id":_stream, "agent_key":agent_key, "path":path})


func close() -> void:
	if not visible:
		return
	_stop_asking()
	_stream = 0
	_renderer = null
	_job = null
	_file = PackedByteArray()
	_clear()
	hide()


## Closes when the terminal it was opened from is no longer the one in front of the player.
func revalidate() -> void:
	if visible and _identity() != _stamp:
		close()


func _identity() -> Array:
	var link := _session.link
	var row: Dictionary = _session.mirror.agents.get(_agent_key, {})
	if row.is_empty() or _session.focused_agent_key != _agent_key or _session.mirror.needs_snapshot \
		or link.state != SessionState.Link.State.READY or link.host_state not in ["", "connected"]:
		return []
	return [_binder.current_floor, row.get("machineId"), row.get("paneId"), row.get("terminalId"), row.get("agentKind")]


func _pc() -> String:
	var machine: Dictionary = _session.mirror.machines.get(_stamp[1], {})
	return str(machine.get("name", _stamp[1]))


func _stop_asking() -> void:
	_timeout.stop()
	_bytes = PackedByteArray()
	if _asking and _session.link.state == SessionState.Link.State.READY:
		_session.link.send({"v":1, "type":"file.close", "stream_id":_stream})
	_asking = false


func _received(frame: Dictionary) -> void:
	if frame.get("type") == "link.state":
		revalidate()
	elif _asking and frame.get("stream_id") == _stream:
		match frame.type:
			"file.info": _show_info(frame)
			"file.end":
				if frame.get("error") == "ambiguous" and frame.get("candidates") is Array:
					var candidates: Array = frame.candidates
					_offer(candidates)
				else:
					_finish(str(frame.get("error", "")))


func _show_info(info: Dictionary) -> void:
	var path: String = info.path
	var file_name: String = info.name
	var size: int = info.size
	_describe(path, file_name, size)
	_renderers = RENDERERS.filter(func(renderer: GDScript) -> bool: return renderer.call("takes", info))
	if _renderers.is_empty():
		_stop_asking()
		_say(NO_PREVIEW, str(info.mime))
		return
	_renderer = _renderers[0]
	if _line and _renderers.size() > 1:
		var at_line := _renderers.filter(func(renderer: GDScript) -> bool: return renderer.call("shows_lines"))
		if at_line:
			_renderer = at_line[0]
	_timeout.start(TIMEOUT)
	_session.link.send({"v":1, "type":"file.read", "stream_id":_stream})


func _append(packet: PackedByteArray) -> void:
	if not _asking or not _renderer or packet.decode_u32(4) != _stream:
		return
	if packet.decode_u32(8) != _seq:
		_fail("failed")
		return
	_seq += 1
	_bytes.append_array(packet.slice(HEADER))
	_timeout.start(TIMEOUT)


func _finish(error: String) -> void:
	_asking = false
	if error or not _renderer:
		_fail(error)
		return
	_file = _bytes
	_stop_asking()
	_start_decode()


func _start_decode() -> void:
	var job := Job.new()
	job.renderer = _renderer
	job.bytes = _file
	_job = job
	job.task = WorkerThreadPool.add_task(_decode.bind(job))
	_jobs.append(job)
	set_process(true)


static func _decode(job: Job) -> void:
	job.result = job.renderer.call("decode", job.bytes)


func _process(_delta: float) -> void:
	for job: Job in _jobs.duplicate():
		if not WorkerThreadPool.is_task_completed(job.task):
			continue
		WorkerThreadPool.wait_for_task_completion(job.task)
		_jobs.erase(job)
		if job == _job:
			_present(job)
	set_process(not _jobs.is_empty())


func _present(job: Job) -> void:
	if job.result.has("error"):
		_fail(str(job.result.error))
		return
	_clear()
	_facts.text = "%s   ·   %s" % [job.result.note, _about] if job.result.has("note") else _about
	if _renderers.size() > 1:
		_switch.text = _next_renderer().call("label")
		_switch.show()
	_view = job.renderer.new()
	_content.add_child(_view)
	_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_view.call("present", job.result.content, _name.text, _line)


func _next_renderer() -> GDScript:
	return _renderers[(_renderers.find(_renderer) + 1) % _renderers.size()]


func _switch_view() -> void:
	_renderer = _next_renderer()
	_start_decode()


func _fail(error: String) -> void:
	_stop_asking()
	if error == "unsupported":
		_say(NO_PREVIEW)
		return
	var reason: String = REASONS.get(error, REASONS.failed)
	_say(reason % _pc() if "%s" in reason else reason)


## Lists the files that share a name. Each is shown whole, so that similar paths can be told apart.
func _offer(paths: Array) -> void:
	_asking = false
	_stop_asking()
	_clear()
	var scroll := ScrollContainer.new()
	_content.add_child(scroll)
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	var list := VBoxContainer.new()
	scroll.add_child(list)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var heading := Label.new()
	list.add_child(heading)
	heading.text = "Several files have this name"
	heading.modulate = UiTheme.IVORY
	for path: Variant in paths:
		if not (path is String and View.safe_path(str(path))):
			continue
		var choice := Button.new()
		list.add_child(choice)
		choice.text = path
		choice.alignment = HORIZONTAL_ALIGNMENT_LEFT
		choice.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
		choice.pressed.connect(open.bind(_agent_key, path, _line))
		_choices.append(choice)
	if _choices.is_empty():
		_fail("failed")
		return
	_choices[0].grab_focus()


func _describe(path: String, file_name: String, size := -1) -> void:
	_name.text = file_name
	_folder.text = path.get_base_dir()
	_about = _pc() if size < 0 else "%s   ·   %s" % [String.humanize_size(size), _pc()]
	_facts.text = _about


func _say(message: String, type := "") -> void:
	_clear()
	_message.text = message
	_type.text = type
	_content.hide()
	_status.show()


func _clear() -> void:
	_status.hide()
	_content.show()
	_choices.clear()
	_view = null
	_switch.hide()
	for view in _content.get_children():
		view.queue_free()


# Mouse and touchpad scroll events go on to the panel and shade, which take every one. Nothing else gets past the viewer.
func _input(event: InputEvent) -> void:
	if not visible or not _session.has_input_focus or event is InputEventMouse or event is InputEventPanGesture:
		return
	get_viewport().set_input_as_handled()
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out"):
		close()
	elif not _choices.is_empty():
		var at := _choices.find(get_viewport().gui_get_focus_owner())
		var step := int(event.is_action_pressed("ui_down", true)) - int(event.is_action_pressed("ui_up", true))
		if step:
			_choices[wrapi(at + step, 0, _choices.size())].grab_focus()
		elif at >= 0 and event.is_action_pressed("ui_accept"):
			_choices[at].pressed.emit()
	elif _view and _view.has_method("key_input"):
		_view.call("key_input", event)


func _build() -> void:
	add_child(_timeout)
	_timeout.one_shot = true
	_timeout.timeout.connect(_fail.bind("timeout"))
	var shade := ColorRect.new()
	add_child(shade)
	shade.color = UiTheme.SCRIM
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.gui_input.connect(func(event: InputEvent) -> void:
		var click := event as InputEventMouseButton
		if click and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
			close())
	shade.add_child(_panel)
	UiTheme.apply(_panel, 16)
	_panel.add_theme_stylebox_override("panel", UiTheme.box(UiTheme.INK, UiTheme.RIM, 22))
	var column := VBoxContainer.new()
	_panel.add_child(column)
	column.add_theme_constant_override("separation", 10)
	for pair: Array in [[_name, _close], [_folder, _facts]]:
		var row := HBoxContainer.new()
		column.add_child(row)
		row.add_theme_constant_override("separation", 24)
		var label: Label = pair[0]
		var side: Control = pair[1]
		row.add_child(label)
		row.add_child(side)
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_close.text = "Close (Esc)"
	_close.focus_mode = Control.FOCUS_NONE
	_close.pressed.connect(close)
	var header := _close.get_parent()
	header.add_child(_switch)
	header.move_child(_switch, _close.get_index())
	_switch.focus_mode = Control.FOCUS_NONE
	_switch.pressed.connect(_switch_view)
	column.add_child(_content)
	_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content.clip_contents = true
	_content.mouse_filter = Control.MOUSE_FILTER_PASS
	column.add_child(_status)
	_status.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_status.alignment = BoxContainer.ALIGNMENT_CENTER
	for label: Label in [_message, _type]:
		_status.add_child(label)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for label: Label in [_name, _message]:
		label.modulate = UiTheme.IVORY
	for label: Label in [_folder, _facts, _type]:
		label.modulate = UiTheme.MUTED


func _resize() -> void:
	var screen := get_viewport().get_visible_rect().size
	var zoom := minf(_session.comfort.number("card_scale") / 100.0, maxf(1.0, minf(screen.x / 440.0, screen.y / 480.0)))
	_panel.theme.default_font_size = roundi(16 * zoom)
	for label: Label in [_name, _message]:
		label.add_theme_font_size_override("font_size", roundi(22 * zoom))
	_panel.size = (screen * COVER).round()
	_panel.position = ((screen - _panel.size) / 2.0).round()


func _exit_tree() -> void:
	var viewport := get_viewport()
	if viewport and viewport.size_changed.is_connected(_resize):
		viewport.size_changed.disconnect(_resize)
	if _session:
		if _session.link.received.is_connected(_received):
			_session.link.received.disconnect(_received)
		if _session.link.file_chunk.is_connected(_append):
			_session.link.file_chunk.disconnect(_append)
		if _session.link.state_changed.is_connected(revalidate):
			_session.link.state_changed.disconnect(revalidate)
		if _session.mirror.changed.is_connected(revalidate):
			_session.mirror.changed.disconnect(revalidate)
		if _session.focus_changed.is_connected(_on_focus_changed):
			_session.focus_changed.disconnect(_on_focus_changed)
		if _session.comfort.changed.is_connected(_resize):
			_session.comfort.changed.disconnect(_resize)
	for job in _jobs:
		WorkerThreadPool.wait_for_task_completion(job.task)
	_jobs.clear()
