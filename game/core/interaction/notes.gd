extends CanvasLayer

## The open path stays fixed even if the room changes hands while editing.
const Link = preload("res://core/link/link.gd")
const Ui = preload("res://core/ui/theme.gd")
const ERRORS := {
	"changed":"Changed in Ovis. Copy your edits before reloading.",
	"denied":"This device can only read notes.",
	"missing":"Note unavailable. Reopen the notebook to refresh.",
	"large":"This note is too large to edit here.",
	"unavailable":"Can't reach notes on this Ovis host.",
}
static var _serial := 0
var list := ItemList.new()
var general := Button.new()
var editor := TextEdit.new()
var _all := Button.new()
var _project := Button.new()
var _search := LineEdit.new()
var _title := Label.new()
var _message := Label.new()
var _save := Button.new()
var _discard := Button.new()
var _timeout := Timer.new()
var _link: Link
var _paths := PackedStringArray()
var _scope: Button
var _path := ""
var _original := ""
var _crlf := false
var _revision := ""
var _request := ""
var _operation := ""


func _init() -> void:
	hide()
	layer = 8
	var shade := ColorRect.new()
	add_child(shade)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.color = Ui.SCRIM
	Ui.apply(shade, 17)
	var panel := PanelContainer.new()
	shade.add_child(panel)
	panel.set_anchor_and_offset(SIDE_RIGHT, 0.92, 0)
	panel.set_anchor_and_offset(SIDE_BOTTOM, 0.9, 0)
	panel.set_anchor_and_offset(SIDE_LEFT, 0.08, 0)
	panel.set_anchor_and_offset(SIDE_TOP, 0.1, 0)
	panel.add_theme_stylebox_override("panel", Ui.box(Ui.INK, Ui.RIM, 20, 2, 18, Ui.SHADOW))
	var page := VBoxContainer.new()
	panel.add_child(page)
	page.add_theme_constant_override("separation", 14)
	_tabs(page)
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 18)
	page.add_child(body)
	_sidebar(body)
	_paper(body)
	_footer(page)
	add_child(_timeout)
	_timeout.one_shot = true
	_timeout.timeout.connect(_failed.bind("unavailable"))


func _tabs(page: VBoxContainer) -> void:
	var tabs := HBoxContainer.new()
	page.add_child(tabs)
	var heading := Label.new()
	heading.text = "Notebook   "
	heading.add_theme_font_size_override("font_size", 24)
	heading.modulate = Ui.BRASS
	tabs.add_child(heading)
	_all.text = "All notes"
	general.text = "General"
	for tab: Button in [_all, _project, general]:
		tabs.add_child(tab)
		tab.toggle_mode = true
		tab.pressed.connect(_switch.bind(tab))
	_project.clip_text = true
	tabs.add_spacer(false)
	var close := Button.new()
	close.text = "Close   Esc"
	close.pressed.connect(_close)
	tabs.add_child(close)


func _sidebar(body: HBoxContainer) -> void:
	var sidebar := VBoxContainer.new()
	body.add_child(sidebar)
	sidebar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sidebar.add_child(_search)
	_search.placeholder_text = "Find a note"
	_search.clear_button_enabled = true
	_search.text_changed.connect(func(_query: String) -> void: _filter())
	_search.text_submitted.connect(func(_query: String) -> void:
		if list.item_count:
			_select(0))
	sidebar.add_child(list)
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("v_separation", 9)
	list.add_theme_stylebox_override("panel", Ui.box(Ui.SURFACE, Ui.BORDER_SUBTLE, 8))
	list.add_theme_stylebox_override("selected", Ui.box(Ui.CONTROL_HOVER))
	list.add_theme_stylebox_override("selected_focus", Ui.box(Ui.CONTROL_HOVER))
	list.add_theme_color_override("font_color", Ui.TEXT_SOFT)
	list.add_theme_color_override("font_selected_color", Ui.BRASS)
	list.item_selected.connect(_select)


func _paper(body: HBoxContainer) -> void:
	var paper := VBoxContainer.new()
	body.add_child(paper)
	paper.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	paper.size_flags_stretch_ratio = 2.2
	paper.add_child(_title)
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title.add_theme_font_size_override("font_size", 20)
	_title.custom_minimum_size.y = 36
	_title.modulate = Ui.IVORY
	paper.add_child(editor)
	editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
	editor.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	editor.placeholder_text = "Choose a note to read or edit."
	editor.add_theme_stylebox_override("normal", Ui.box(Ui.SURFACE, Ui.BORDER_SUBTLE, 14))
	editor.add_theme_stylebox_override("read_only", Ui.box(Ui.SURFACE, Ui.BORDER_SUBTLE, 14))
	editor.add_theme_stylebox_override("focus", Ui.box(Color.TRANSPARENT, Ui.RIM))
	editor.add_theme_color_override("font_color", Ui.IVORY)
	editor.add_theme_constant_override("line_spacing", 5)
	editor.text_changed.connect(_edited)


func _footer(page: VBoxContainer) -> void:
	var footer := HBoxContainer.new()
	page.add_child(footer)
	footer.add_child(_message)
	_message.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message.modulate = Ui.BRASS
	footer.add_child(_discard)
	_discard.text = "Discard edits"
	_discard.pressed.connect(_revert)
	footer.add_child(_save)
	_save.text = "Save   Ctrl+S"
	_save.pressed.connect(_write)


func setup(link: Link) -> void:
	_link = link
	link.received.connect(_receive)
	link.state_changed.connect(func() -> void:
		if _request and _link.state != Link.State.READY:
			_failed("unavailable"))


func open(workspace: String, all := false) -> void:
	if visible:
		return
	_project.text = workspace
	_project.custom_minimum_size.x = clampf(_project.get_theme_font("font").get_string_size(_project.text).x + 26, 120, 200)
	_project.tooltip_text = workspace
	_project.visible = not workspace.is_empty()
	show()
	_switch(_all if all else general if workspace.is_empty() else _project)
	_send("notes.list")
	_search.grab_focus()


func _dirty() -> bool:
	return editor.text != _original


func _guard() -> bool:
	if _operation == "notes.save":
		return true
	if _dirty():
		_message.text = "Save or discard your edits first."
		return true
	return false


func _close() -> void:
	if _guard():
		return
	_finish()
	_paths.clear()
	_clear_note()
	list.clear()
	_search.clear()
	hide()


func _switch(tab: Button) -> void:
	if not _guard():
		_scope = tab
		_search.clear()
		_clear_note()
		_filter()
	for button: Button in [_all, _project, general]:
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
		var title := path.trim_prefix(_project.text + "/") if _scope == _project else path
		var index := list.add_item(title.get_basename())
		list.set_item_metadata(index, path)
		list.set_item_tooltip(index, path)
		if path == _path:
			list.select(index)
	if not _operation and not _path and not _paths.is_empty():
		_message.text = "" if list.item_count else "No matching notes."


func _clear_note() -> void:
	if _operation == "notes.read":
		_finish()
	_path = ""
	_title.text = ""
	_original = ""
	_revision = ""
	editor.text = ""
	editor.clear_undo_history()
	editor.editable = false
	_edited()


func _select(index: int) -> void:
	if _guard():
		_filter()
		return
	var path: String = list.get_item_metadata(index)
	_clear_note()
	list.select(index)
	_path = path
	_title.text = path.get_basename()
	_send("notes.read", {"path":path})


func _edited() -> void:
	_save.disabled = not _dirty() or not editor.editable
	_discard.disabled = _save.disabled
	_discard.text = "Discard edits"
	_message.text = "Unsaved edits" if _dirty() else ""


func _revert() -> void:
	if _discard.text != "Confirm discard":
		_discard.text = "Confirm discard"
		return
	editor.text = _original
	_edited()
	editor.editable = false
	_send("notes.read", {"path":_path})


func _write() -> void:
	if not _dirty() or not editor.editable:
		return
	editor.editable = false
	_edited()
	var text := editor.text.replace("\n", "\r\n") if _crlf else editor.text
	_send("notes.save", {"path":_path, "revision":_revision, "text":text})


func _send(kind: String, frame := {}) -> void:
	_serial += 1
	_request = "note-%d" % _serial
	_operation = kind
	if _link.state != Link.State.READY:
		_failed("unavailable")
		return
	_message.text = "Saving…" if kind == "notes.save" else "Loading…"
	_timeout.start(20)
	frame.merge({"v":1, "type":kind, "id":_request})
	_link.send(frame)


func _finish() -> void:
	_timeout.stop()
	_request = ""
	_operation = ""


func _failed(reason: String) -> void:
	if _operation == "notes.save":
		editor.editable = true
		_edited()
	_finish()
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
		if _paths.is_empty():
			_message.text = "No notes yet."
		return
	if kind == "notes.read":
		# TextEdit normalizes CRLF on assignment. Restore it only when writing.
		var source: String = frame.text
		_crlf = source.contains("\r\n")
		editor.text = source
		editor.clear_undo_history()
	_revision = frame.revision
	_original = editor.text
	editor.editable = true
	_edited()
	if kind == "notes.save":
		_message.text = "Saved"
	editor.grab_focus()


func handle(event: InputEvent) -> bool:
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out") or event.is_action_pressed("notes_menu", false, true):
		_close()
		return true
	var key := event as InputEventKey
	if key and key.pressed and key.ctrl_pressed and key.keycode == KEY_S:
		if not key.echo:
			_write()
		return true
	return false
