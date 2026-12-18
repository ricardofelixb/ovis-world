extends Sprite3D

# Keep the card legible at the stool across aspect ratios, FOV and comfort scale.
const BRASS := Color("ffda92")
var title := Label.new()
var notice := Label.new()
var stop_button := Button.new()
var _view := SubViewport.new()
var _theme := Theme.new()
var _hover := false
var _last_view_size := Vector2.ZERO
var _last_fov := -1.0
var _last_card_size := Vector2i.ZERO


func build_surface() -> void:
	_view.disable_3d = true
	_view.msaa_2d = Viewport.MSAA_DISABLED
	_view.use_hdr_2d = false
	_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_view)
	texture = _view.get_texture()
	texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	no_depth_test = true
	visibility_changed.connect(func() -> void:
		if not visible:
			_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
		else:
			_request_paint())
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
	var head := HBoxContainer.new()
	stack.add_child(head)
	head.add_theme_constant_override("separation", 16)
	title.modulate = BRASS
	title.clip_text = true
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	stop_button.text = "Stop speaking"
	head.add_child(stop_button)
	stop_button.add_theme_color_override("font_color", BRASS)
	notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stack.add_child(notice)


func _request_paint() -> void:
	if visible:
		_view.render_target_update_mode = SubViewport.UPDATE_ONCE


func _process(_delta: float) -> void:
	if not visible:
		return
	var eye := get_parent() as Camera3D
	var size := get_viewport().get_visible_rect().size
	if size == _last_view_size and is_equal_approx(eye.fov, _last_fov) and _view.size == _last_card_size:
		return
	_last_view_size = size
	_last_fov = eye.fov
	_last_card_size = _view.size
	var height := 2 * 0.38 * tan(deg_to_rad(eye.fov / 2))
	pixel_size = minf(height / 810, height * size.aspect() * 0.94 / _view.size.x)
	var y := (pixel_size * _view.size.y - height) / 2 + height * 0.025
	position = Vector3(0, y, -0.38)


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
	_request_paint()
