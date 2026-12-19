extends Control

const IVORY := Color("fff3d9")
const RETICLE_GAP := 24.0
const RISE := 7.0
const KEY_DEPTH := 2.0
var caption_space := 0.0:
	set(value):
		if caption_space == value:
			return
		caption_space = value
		if _action.visible:
			_layout()
			_set_progress(_progress)
var _action := Label.new()
var _key := Label.new()
var _title := Label.new()
var _secondary := Label.new()
var _glass := StyleBoxFlat.new()
var _rim := StyleBoxFlat.new()
var _face := StyleBoxFlat.new()
var _unit := 1.0
var _target := ""
var _secondary_text := ""
var _code := KEY_NONE
var _progress := 1.0
var _duration := 0.0
var _lift := 0.0
var _above := false


func _init() -> void:
	name = "Reticle"
	hide()
	mouse_filter = MOUSE_FILTER_IGNORE
	auto_translate_mode = AUTO_TRANSLATE_MODE_DISABLED
	# Keep the full accessible label, but typeset the key and title separately.
	add_child(_action)
	_action.name = "Action"
	_action.hide()
	_action.visible_characters = 0
	_action.max_lines_visible = 1
	_action.draw.connect(_draw_plate)
	_typeset(_key, "Key", Color("272219"), 0.75)
	_key.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_key.resize_font_to_fit = true
	_typeset(_title, "Title", IVORY, 0.32)
	add_child(_secondary)
	_secondary.name = "Secondary"
	_secondary.hide()
	_secondary.mouse_filter = MOUSE_FILTER_IGNORE
	_secondary.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_secondary.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_secondary.max_lines_visible = 1
	_secondary.add_theme_color_override("font_color", Color(0.75, 0.82, 0.81, 0.82))
	_secondary.add_theme_constant_override("outline_size", 4)
	_secondary.add_theme_color_override("font_outline_color", Color(0.02, 0.05, 0.08, 0.72))
	_style_plate()


func _style_plate() -> void:
	_glass.bg_color = Color("101922dc")
	_glass.border_color = Color("ffe2ab66")
	_glass.set_border_width_all(1)
	_glass.shadow_color = Color("03090f55")
	_rim.bg_color = Color("ad834c")
	_rim.shadow_color = Color("03090f9e")
	_face.bg_color = Color("ffe7b6")
	_face.border_color = Color("fff6da")
	_face.border_width_top = 1


func _typeset(label: Label, id: String, color: Color, weight: float) -> void:
	_action.add_child(label)
	label.name = id
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.clip_text = true
	label.max_lines_visible = 1
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS_FORCE
	var font := FontVariation.new()
	font.variation_embolden = weight
	label.add_theme_font_override("font", font)
	label.add_theme_color_override("font_color", color)


func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_CENTER)
	set_process(false)
	get_viewport().size_changed.connect(_resize)
	_resize()


func aim(roaming: bool, action: String, code: Key, still: bool, secondary := "") -> void:
	if not roaming:
		if visible:
			hide()
			_action.hide()
			_secondary.hide()
			_target = ""
			_secondary_text = ""
			_progress = 1.0
			set_process(false)
		return
	if not visible:
		show()
	var clean_secondary := "" if action.is_empty() else secondary
	if _target == action and (action.is_empty() or _code == code) and _secondary_text == clean_secondary:
		if still and is_processing():
			_set_progress(1.0)
		return
	if _target == action and (action.is_empty() or _code == code):
		_secondary_text = clean_secondary
		_update_secondary()
		_layout()
		_set_progress(_progress)
		return

	_secondary_text = clean_secondary
	_transition(action, code, still)


func _transition(action: String, code: Key, still: bool) -> void:
	var changing := _action.visible and not action.is_empty()
	_target = action
	_code = code
	_action.visible = not action.is_empty()
	_update_secondary()
	if not _action.visible:
		_progress = 1.0
		set_process(false)
		return
	_key.text = OS.get_keycode_string(code)
	_action.text = _key.text + " · " + action
	_title.text = action.replace("\n", " ").replace("\r", " ").replace("\t", " ")
	_layout()
	_lift = 3.0 if changing else RISE
	_duration = 0.12 if changing else 0.18
	_set_progress(1.0 if still else 0.0)


func _update_secondary() -> void:
	_secondary.visible = _action.visible and not _secondary_text.is_empty()
	_secondary.text = _secondary_text


func _process(delta: float) -> void:
	_set_progress(minf(1.0, _progress + delta / _duration))


func _set_progress(value: float) -> void:
	_progress = value
	set_process(value < 1.0)
	if _action.visible:
		var remaining := pow(1.0 - value, 3)
		var offset := roundf((RETICLE_GAP + _lift * remaining) * _unit)
		_action.position.y = -offset - _action.size.y if _above else offset
		_action.modulate.a = 1.0 - 0.1 * _lift * remaining
		if _secondary.visible:
			var gap := roundf(5 * _unit)
			_secondary.position.y = _action.position.y - _secondary.size.y - gap if _above else _action.position.y + _action.size.y + gap
			_secondary.modulate.a = _action.modulate.a


func _resize() -> void:
	var view := get_viewport_rect().size
	_unit = clampf(minf(view.x / 1536, view.y / 864), 0.9, 2.5)
	_glass.set_corner_radius_all(roundi(7 * _unit))
	_glass.shadow_size = roundi(5 * _unit)
	_glass.shadow_offset.y = roundf(2 * _unit)
	_rim.set_corner_radius_all(roundi(4 * _unit))
	_rim.shadow_size = roundi(1 * _unit)
	_rim.shadow_offset.y = roundf(1 * _unit)
	_face.set_corner_radius_all(roundi(4 * _unit))
	_key.maximum_font_size = roundi(12 * _unit)
	_title.add_theme_font_size_override("font_size", roundi(13 * _unit))
	_secondary.add_theme_font_size_override("font_size", roundi(12 * _unit))
	if _action.visible:
		_layout()
		_set_progress(_progress)


func _layout() -> void:
	var view := get_viewport_rect().size
	var limit := floorf(minf(360 * _unit, view.x - 24 * _unit))
	var pad := roundf(5 * _unit)
	var gap := roundf(7 * _unit)
	var key_width := ceilf(maxf(20 * _unit, _text_width(_key, _key.maximum_font_size) + 10 * _unit))
	key_width = minf(key_width, floorf(limit * 0.5))
	var inset := pad + key_width + gap
	var width := minf(limit, inset + ceilf(_text_width(_title, _title.get_theme_font_size("font_size"))) + 2 * pad)
	_action.size = Vector2(width, roundf(28 * _unit))
	_action.position.x = -roundf(width * 0.5)
	_key.position = Vector2(pad, pad)
	_key.size = Vector2(key_width, _action.size.y - 2 * pad - roundf(KEY_DEPTH * _unit))
	_title.position = Vector2(inset, 0)
	_title.size = Vector2(maxf(0, width - inset - pad), _action.size.y)
	var extra_height := 0.0
	if _secondary.visible:
		var sfont := _secondary.get_theme_font("font")
		var ssize := roundi(12 * _unit)
		var sw := minf(limit, ceilf(sfont.get_string_size(_secondary.text, HORIZONTAL_ALIGNMENT_LEFT, -1, ssize).x) + 12 * _unit)
		var sh := roundf(18 * _unit)
		_secondary.size = Vector2(sw, sh)
		_secondary.position.x = -roundf(sw * 0.5)
		extra_height = sh + roundf(5 * _unit)
	_above = view.y * 0.5 < caption_space + _action.size.y + extra_height + (RETICLE_GAP + RISE) * _unit + _glass.shadow_size
	_action.queue_redraw()


func _text_width(label: Label, font_size: int) -> float:
	var font := label.get_theme_font("font")
	return font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x


func _draw_plate() -> void:
	_action.draw_style_box(_glass, Rect2(Vector2.ZERO, _action.size))
	var cap := _key.get_rect()
	_action.draw_style_box(_rim, cap.grow_side(SIDE_BOTTOM, roundf(KEY_DEPTH * _unit)))
	_action.draw_style_box(_face, cap)
