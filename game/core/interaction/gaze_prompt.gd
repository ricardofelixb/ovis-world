extends Control

const GOLD := Color("ffda92")
const IVORY := Color("fff3d9")
const INK := Color("09141cce")
var _action := Label.new()
var _target := ""
var _code := KEY_NONE
var _focus := 0.0
var _from_focus := 0.0
var _progress := 1.0
var _duration := 0.0
var _lift := 0.0


func _init() -> void:
	name = "Reticle"
	hide()
	mouse_filter = MOUSE_FILTER_IGNORE
	add_child(_action)
	_action.name = "Action"
	_action.hide()
	_action.mouse_filter = MOUSE_FILTER_IGNORE
	_action.grow_horizontal = GROW_DIRECTION_BOTH
	_action.self_modulate = IVORY
	_action.add_theme_constant_override("outline_size", 5)


func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_CENTER)
	set_process(false)


func aim(roaming: bool, action: String, code: Key, still: bool) -> void:
	if not roaming:
		if visible:
			hide()
			_action.hide()
			_target = ""
			_focus = 0.0
			set_process(false)
		return
	if not visible:
		show()
	if _target == action and (action.is_empty() or _code == code):
		if still and is_processing():
			_set_progress(1.0)
		return

	var changing := _action.visible and not action.is_empty()
	_target = action
	_code = code
	_action.visible = not action.is_empty()
	if _action.visible:
		_action.text = OS.get_keycode_string(code) + " · " + action
	_from_focus = _focus
	_lift = 3.0 if changing else 7.0
	_duration = 0.12 if changing or action.is_empty() else 0.18
	_set_progress(1.0 if still else 0.0)


func _process(delta: float) -> void:
	_set_progress(minf(1.0, _progress + delta / _duration))


func _set_progress(value: float) -> void:
	_progress = value
	set_process(value < 1.0)
	var remaining := pow(1.0 - value, 3)
	_focus = lerpf(float(_action.visible), _from_focus, remaining)
	if _action.visible:
		_action.position.y = 24 + roundf(_lift * remaining)
		_action.modulate.a = 1.0 - 0.1 * _lift * remaining
	queue_redraw()


func _draw() -> void:
	draw_circle(Vector2.ZERO, 3.4, INK, true, -1, true)
	draw_circle(Vector2.ZERO, 2.1, IVORY, true, -1, true)
	if _focus > 0:
		var radius := lerpf(14.0, 8.0, _focus)
		for side in 2:
			var angle := side * PI
			draw_arc(Vector2.ZERO, radius, angle - 1.28, angle + 1.28, 24, Color(INK, 0.65 * _focus), 3, true)
			draw_arc(Vector2.ZERO, radius, angle - 1.28, angle + 1.28, 24, Color(GOLD, _focus), 1.35, true)
