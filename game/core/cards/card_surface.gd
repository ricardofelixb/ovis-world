extends Sprite3D

# Keep the card legible at the stool across aspect ratios, FOV and comfort scale.
const BRASS := Color("ffda92")
var title := Label.new()
var notice := Label.new()
var editor := TextEdit.new()
var send_button := Button.new()
var discard_button := Button.new()
var glyph := Control.new()
var expanded := false
var _view := SubViewport.new()
var _theme := Theme.new()
var _hover := false


func build_surface() -> void:
	_view.disable_3d = true
	add_child(_view)
	texture = _view.get_texture()
	texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	no_depth_test = true
	var panel := PanelContainer.new()
	_view.add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var paper := StyleBoxFlat.new()
	paper.bg_color = Color("131f2a")
	paper.border_color = BRASS
	paper.border_width_top = 3
	paper.set_content_margin_all(12)
	panel.add_theme_stylebox_override("panel", paper)
	panel.theme = _theme
	var stack := VBoxContainer.new()
	panel.add_child(stack)
	_header(stack)
	_body(stack)


func _header(stack: VBoxContainer) -> void:
	var head := HBoxContainer.new()
	stack.add_child(head)
	head.add_theme_constant_override("separation", 16)
	glyph.custom_minimum_size.x = 40
	glyph.draw.connect(_draw_mic)
	head.add_child(glyph)
	title.modulate = BRASS
	title.clip_text = true
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	discard_button.text = "Discard"
	head.add_child(discard_button)
	send_button.text = "Send"
	head.add_child(send_button)
	send_button.custom_minimum_size.x = 124
	send_button.add_theme_color_override("font_color", BRASS)


func _draw_mic() -> void:
	glyph.draw_line(Vector2(20, 7), Vector2(20, 16), BRASS, 10, true)
	glyph.draw_arc(Vector2(20, 15), 10, 0, PI, 20, BRASS, 3, true)
	glyph.draw_line(Vector2(20, 25), Vector2(20, 31), BRASS, 3)


func _body(stack: VBoxContainer) -> void:
	editor.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
	editor.placeholder_text = "Type your message"
	editor.add_theme_color_override("font_readonly_color", Color.WHITE)
	notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	notice.modulate = BRASS
	stack.add_child(notice)
	stack.add_child(editor)


func layout(scale_percent: int) -> void:
	_theme.default_font_size = roundi(23 * scale_percent / 100.0)
	_view.size = Vector2i(910, 10 + scale_percent * 3 if expanded else 28 + roundi(scale_percent * 0.5))
	editor.visible = expanded
	send_button.visible = expanded
	discard_button.visible = expanded
	notice.visible = expanded


func _process(_delta: float) -> void:
	if not visible:
		return
	var eye := get_parent() as Camera3D
	var size := get_viewport().get_visible_rect().size
	var height := 2 * 0.38 * tan(deg_to_rad(eye.fov / 2))
	pixel_size = minf(height / 810, height * size.aspect() * 0.94 / _view.size.x)
	var y := (pixel_size * _view.size.y - height) / 2 + height * 0.025
	position = Vector3(0, y if expanded else -y, -0.38)


func _pixel(event: InputEventMouse) -> Vector2:
	var eye := get_parent() as Camera3D
	var center := eye.unproject_position(global_position)
	var width := eye.unproject_position(to_global(Vector3.RIGHT * pixel_size)).x - center.x
	return (event.position - center) / width + Vector2(_view.size) / 2


func inside(event: InputEventMouse) -> bool:
	return Rect2(Vector2.ZERO, _view.size).has_point(_pixel(event))


func forward(event: InputEvent) -> void:
	if event is InputEventMouse:
		var mouse := event.duplicate() as InputEventMouse
		mouse.position = _pixel(mouse)
		mouse.global_position = mouse.position
		if not _hover:
			_hover = true
			_view.notify_mouse_entered()
		_view.push_input(mouse, true)
	else:
		_view.push_input(event, true)
