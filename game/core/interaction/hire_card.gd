extends CanvasLayer

const Binder = preload("res://core/presentation/desk_binder.gd")
const SessionState = preload("res://core/session.gd")
const Palette = preload("res://core/arrival/floor_picker.gd")
static var _serial := 0
var _session: SessionState
var _binder: Binder
var _floor: int
var _desk: int
var _room: Dictionary
var _id := ""
var _status := Label.new()
var _close := Button.new()


func setup(session: SessionState, binder: Binder) -> void:
	_session = session
	_binder = binder
	hide()
	layer = 4
	var shade := ColorRect.new()
	add_child(shade)
	shade.color = Color(0.01, 0.03, 0.05, 0.5)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var layout := VBoxContainer.new()
	shade.add_child(layout)
	layout.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	layout.grow_horizontal = Control.GROW_DIRECTION_BOTH
	layout.grow_vertical = Control.GROW_DIRECTION_BOTH
	_status.modulate = Palette.BRASS
	layout.add_child(_status)
	layout.add_child(_close)
	_close.text = "Cancel"
	_close.pressed.connect(close)


func open(stamp: Array) -> void:
	_floor = stamp[0]
	_desk = stamp[1]
	_room = stamp[2]
	if not _valid():
		return
	_status.text = "Checking Ovis for available agents…"
	show()
	_close.grab_focus()
	_serial += 1
	_id = "hire-%d" % _serial
	_session.link.send({"v":1, "type":"hire.options", "id":_id})


func _valid() -> bool:
	return _floor == _binder.current_floor and _binder.vacancy(_floor, _desk) == _room


func revalidate() -> void:
	if visible and not _valid():
		close()


func close() -> void:
	_id = ""
	hide()


func _input(event: InputEvent) -> void:
	if visible and (event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out")):
		get_viewport().set_input_as_handled()
		close()


func _shortcut_input(_event: InputEvent) -> void:
	if visible:
		get_viewport().set_input_as_handled()
