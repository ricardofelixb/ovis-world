extends CanvasLayer

## Keep the workspace and path fixed while editing, even if the room changes hands.
const Link = preload("res://core/link/link.gd")
const SessionState = preload("res://core/session.gd")
const Notebook = preload("res://core/presentation/notebook.gd")
const ERRORS := {
	"changed":"Changed in Ovis. Copy your edits before reloading.",
	"denied":"This device can only read notes.",
	"missing":"Reopen the notebook to refresh.",
	"large":"This note is too large to edit here.",
	"unavailable":"Can't reach notes on this Ovis host.",
	"unsupported":"Update the Ovis host to create notes.",
	"taken":"That title is taken. Choose another.",
	"invalid":"Choose a plain title up to 120 characters.",
}
static var _serial := 0
static var _spaces := RegEx.create_from_string("\\s+")
var page := preload("journal_pages.gd").new()
var motion := preload("journal_motion.gd").new()
var list := page.list
var general := page.general
var editor := page.editor
var _project := page.project
var _search := page.search
var _message := page.message
var _title := page.title
var _timeout := Timer.new()
var _autosave := Timer.new()
var _session: SessionState
var _link: Link
var _paths := PackedStringArray()
var _scope: Button
var _path := ""
var _original := ""
var _sent := ""
var _crlf := false
var _revision := ""
var _request := ""
var _operation := ""
var _new := false
var _paused := false


func _init() -> void:
	hide()
	layer = 8
	add_child(motion)
	add_child(page)
	motion.returned.connect(_closed)
	for tab: Button in [page.all, _project, general]:
		tab.pressed.connect(_switch.bind(tab))
	page.close.pressed.connect(_back)
	page.create.pressed.connect(_blank)
	page.save.pressed.connect(_write)
	page.discard.pressed.connect(_revert)
	list.item_selected.connect(_select)
	list.item_activated.connect(_select)
	_search.text_changed.connect(func(_query: String) -> void: _filter())
	_search.text_submitted.connect(func(_query: String) -> void:
		if list.item_count:
			_select(0))
	_title.text_changed.connect(func(_name: String) -> void: _edited())
	_title.text_submitted.connect(func(_name: String) -> void: editor.grab_focus())
	editor.text_changed.connect(_edited)
	for timer: Timer in [_timeout, _autosave]:
		add_child(timer)
		timer.one_shot = true
	_timeout.timeout.connect(_failed.bind("unavailable"))
	_autosave.timeout.connect(_write)


func setup(session: SessionState, eye: Camera3D) -> void:
	_session = session
	_link = session.link
	motion.setup(session, eye, page)
	_link.received.connect(_receive)
	_link.state_changed.connect(func() -> void:
		if _request and _link.state != Link.State.READY:
			_failed("unavailable"))


func open(workspace: String, all: bool, station: Notebook) -> void:
	if visible:
		return
	_project.text = workspace
	_project.tooltip_text = workspace
	_project.visible = not workspace.is_empty()
	show()
	page.reduced_motion = _session.reduced_motion
	motion.pick_up(station)
	_switch(page.all if all else general if workspace.is_empty() else _project)
	_send("notes.list")


func _dirty() -> bool:
	return editor.text != _original or (_new and not _title.text.is_empty())


func _writing() -> bool:
	return _operation == "notes.save" or _operation == "notes.create"


func _guard() -> bool:
	if motion.closing or _writing():
		return true
	if _dirty():
		if not _paused:
			_message.text = "Save or discard your edits first."
		if not page.discard.visible:
			page.recovery(true)
		return true
	return false


func _close() -> void:
	if not _guard():
		_remember()
		_finish()
		editor.editable = false
		_title.editable = false
		motion.put_back()


func _closed() -> void:
	hide()
	_paths.clear()
	_clear_note()
	list.clear()
	_search.clear()


func _section() -> String:
	return "/" if _scope == page.all else _folder()


func _remember() -> void:
	if _path and editor.editable and not _new:
		_session.note_bookmarks[_section()] = _path
		_session.note_carets[_path] = Vector2i(editor.get_caret_column(), editor.get_caret_line())


func _resume() -> void:
	if not list.item_count:
		return
	var path: String = _session.note_bookmarks.get(_section(), "")
	for index in list.item_count:
		if list.get_item_metadata(index) == path:
			_select(index, false, false)
			return
	_select(0, false, false)


func _switch(tab: Button) -> void:
	if not _guard():
		_remember()
		_scope = tab
		_search.clear()
		_clear_note()
		_filter()
		list.grab_focus()
		_resume()
	for button: Button in [page.all, _project, general]:
		button.set_pressed_no_signal(button == _scope)


func _filter() -> void:
	list.clear()
	var query := _search.text.strip_edges()
	for path: String in _paths:
		if _scope == general and "/" in path:
			continue
		if _scope == _project and not path.begins_with(_project.text + "/"):
			continue
		if query and path.findn(query) < 0:
			continue
		var label := path.trim_prefix(_project.text + "/") if _scope == _project else path
		var index := list.add_item(label.get_basename().replace("/", "  /  "))
		list.set_item_metadata(index, path)
		list.set_item_tooltip(index, path)
		if path == _path:
			list.select(index)
	page.number()
	if not _operation and not _path and not _new:
		_message.text = "" if list.item_count else "No matching notes."


func _folder() -> String:
	return _project.text if _scope == _project else ""


func _clear_note() -> void:
	if _operation == "notes.read":
		_finish()
	_autosave.stop()
	_new = false
	_paused = false
	_crlf = false
	_path = ""
	_title.text = ""
	_title.editable = false
	_title.max_length = 0
	page.folder.text = _folder() if _folder() else "General"
	_original = ""
	_sent = ""
	_revision = ""
	editor.text = ""
	editor.clear_undo_history()
	editor.editable = false
	editor.placeholder_text = ""
	_title.hide()
	_edited()


func _blank() -> void:
	if _guard() or _operation == "notes.list":
		return
	_remember()
	_clear_note()
	list.deselect_all()
	page.number()
	_new = true
	_title.editable = true
	_title.max_length = 123
	_title.show()
	editor.editable = true
	editor.placeholder_text = "Start writing…"
	_title.grab_focus()
	_message.text = "Give your note a title."
	motion.turn(1)


func _step(direction: int) -> void:
	var index := maxi(0, page.index() + direction)
	if index < list.item_count:
		_select(index, false)


func _select(index: int, write := true, flip := true) -> void:
	var path: String = list.get_item_metadata(index)
	if path == _path and (editor.editable or _operation == "notes.read"):
		if write:
			editor.grab_focus()
		return
	if _guard():
		_filter()
		return
	_remember()
	if flip:
		motion.turn(-1 if _path and index < page.current else 1)
	_clear_note()
	list.select(index)
	list.ensure_current_is_visible()
	page.number()
	_path = path
	_title.show()
	_title.text = path.get_file().get_basename()
	page.folder.text = path.get_base_dir() if "/" in path else "General"
	if write:
		editor.grab_focus()
	_send("notes.read", {"path":path})


func _edited() -> void:
	_autosave.stop()
	var dirty := _dirty()
	var incomplete := _new and (editor.text.is_empty() or _title.text.strip_edges().is_empty())
	page.recovery(dirty and not _writing() and (_paused or incomplete))
	if _writing():
		return
	if not dirty:
		_paused = false
	if _paused:
		return
	_message.text = ""
	if dirty:
		if _new and _title.text.strip_edges().is_empty():
			_message.text = "Give your note a title."
		elif not _new or not editor.text.is_empty():
			_autosave.start(0.85)


func _revert() -> void:
	_autosave.stop()
	if page.discard.text != "Confirm":
		page.recovery(true)
		page.discard.text = "Confirm"
		return
	list.grab_focus()
	if _new:
		_clear_note()
		_resume()
		return
	editor.text = _original
	editor.editable = false
	_edited()
	_send("notes.read", {"path":_path})


func _write() -> void:
	_autosave.stop()
	if not _dirty() or not editor.editable or _operation:
		return
	_sent = editor.text
	if _new:
		var title := _spaces.sub(_title.text, " ", true).strip_edges().trim_suffix(".md").strip_edges()
		if not title or title.length() > 120 or title.begins_with(".") or not title.is_valid_filename() or (_folder() and not _folder().is_valid_filename()):
			_failed("invalid")
			return
		_path = _folder().path_join(title + ".md")
		_title.editable = false
		_send("notes.create", {"path":_path, "text":_sent})
	else:
		var text := _sent.replace("\n", "\r\n") if _crlf else _sent
		_send("notes.save", {"path":_path, "revision":_revision, "text":text})


func _send(kind: String, frame := {}) -> void:
	_serial += 1
	_request = "note-%d" % _serial
	_operation = kind
	page.create.disabled = kind == "notes.list"
	if _writing():
		page.recovery(false)
	if _link.state != Link.State.READY:
		_failed("unavailable")
		return
	_message.text = "Saving…" if _writing() else "Loading…"
	_timeout.start(20)
	frame.merge({"v":1, "type":kind, "id":_request})
	_link.send(frame)


func _finish() -> void:
	_timeout.stop()
	_request = ""
	_operation = ""
	page.create.disabled = false


func _failed(reason: String) -> void:
	_finish()
	if _new:
		_title.editable = true
		_path = ""
	_paused = true
	_edited()
	_message.text = ERRORS.get(reason, ERRORS.unavailable)


func _receive(frame: Dictionary) -> void:
	if not _request or frame.type != "notes.result" or frame.get("id") != _request:
		return
	if frame.has("error"):
		_failed(str(frame.error))
		return
	var kind := _operation
	_finish()
	_message.text = ""
	if kind == "notes.list":
		var paths: Array = frame.paths
		_paths = PackedStringArray(paths)
		_filter()
		_resume()
		if _paths.is_empty():
			_message.text = "No notes yet."
		return
	_revision = frame.revision
	_paused = false
	if kind == "notes.read":
		var source: String = frame.text
		_crlf = source.contains("\r\n")
		editor.text = source
		editor.clear_undo_history()
		_original = editor.text
		editor.editable = true
		editor.placeholder_text = "Start writing…"
		var caret: Vector2i = _session.note_carets.get(_path, Vector2i.ZERO)
		editor.set_caret_line(mini(caret.y, editor.get_line_count() - 1))
		editor.set_caret_column(mini(caret.x, editor.get_line(editor.get_caret_line()).length()))
	else:
		if kind == "notes.create":
			_new = false
			_title.text = _path.get_file().get_basename()
			if _paths.has(_path):
				_paths.remove_at(_paths.find(_path))
			_paths.insert(0, _path)
			_search.clear()
			_filter()
		_original = _sent
	_edited()


func _back() -> void:
	if not (editor.has_focus() or _title.has_focus() or _search.has_focus()):
		_close()
		return
	_search.clear()
	_filter()
	list.ensure_current_is_visible()
	list.grab_focus()


func handle(event: InputEvent) -> bool:
	if motion.closing:
		return true
	if event.is_action_pressed("notes_menu", false, true):
		_close()
		return true
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out"):
		_back()
		return true
	var key := event as InputEventKey
	if not key or not key.pressed or key.alt_pressed or key.meta_pressed:
		return false
	if key.ctrl_pressed:
		return _shortcut(key)
	if key.shift_pressed or not list.has_focus():
		return false
	return _browse(key.keycode)


func _shortcut(key: InputEventKey) -> bool:
	if key.shift_pressed:
		if key.keycode != KEY_D:
			return false
		if not key.echo and _dirty() and editor.editable and not _writing():
			_revert()
	elif key.keycode == KEY_N:
		if not key.echo:
			_blank()
	elif key.keycode == KEY_S:
		if not key.echo:
			_write()
	elif key.keycode in [KEY_ENTER, KEY_KP_ENTER] and editor.has_focus() and editor.on_task():
		if not key.echo:
			editor.toggle_task(editor.get_caret_line())
	else:
		return false
	return true


func _browse(code: Key) -> bool:
	match code:
		KEY_J, KEY_DOWN:
			_step(1)
		KEY_K, KEY_UP:
			_step(-1)
		KEY_LEFT, KEY_RIGHT:
			var tabs := [page.all, _project, general] if _project.visible else [page.all, general]
			var step := 1 if code == KEY_RIGHT else -1
			var tab: Button = tabs[posmod(tabs.find(_scope) + step, tabs.size())]
			_switch(tab)
		KEY_SLASH:
			_search.grab_focus()
			_search.select_all()
		KEY_ENTER, KEY_KP_ENTER:
			if _new:
				(_title if _title.text.is_empty() else editor).grab_focus()
			elif list.item_count:
				_select(maxi(0, page.index()))
		_:
			return false
	return true
