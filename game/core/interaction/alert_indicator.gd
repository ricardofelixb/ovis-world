extends CanvasLayer

const SessionState = preload("res://core/session.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const Board = preload("res://core/presentation/operations_board.gd")
const Notice = preload("lead_notice.gd")

var target_key := ""
var direction := Vector2.ZERO
var indicator_position := Vector2.ZERO

var _session: SessionState
var _binder: Binder
var _notice: Notice
var _camera: Camera3D
var _unit := 1.0
var _accent := Notice.ACCENTS[0]
var _pill := Control.new()
var _box := StyleBoxFlat.new()
var _label := Label.new()


func setup(session: SessionState, binder: Binder, notice: Notice, camera: Camera3D) -> void:
	_session = session
	_binder = binder
	_notice = notice
	_camera = camera
	layer = 2
	hide()
	_pill.name = "Indicator"
	_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pill.focus_mode = Control.FOCUS_NONE
	_pill.auto_translate_mode = AUTO_TRANSLATE_MODE_DISABLED
	add_child(_pill)
	_box.bg_color = Color("101922e6")
	_box.set_border_width_all(1)
	_box.shadow_color = Color("03090f66")
	_pill.draw.connect(_draw_pill)
	_label.name = "Target"
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.focus_mode = Control.FOCUS_NONE
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_label.clip_text = true
	_label.max_lines_visible = 1
	_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS_FORCE
	var font := FontVariation.new()
	font.variation_embolden = 0.45
	_label.add_theme_font_override("font", font)
	_label.add_theme_color_override("font_color", Color("fff5e0"))
	_pill.add_child(_label)


func refresh(roaming: bool) -> void:
	if not roaming or not is_inside_tree() or not _camera or not _binder or not _notice \
		or _binder.stale or _session.mirror.needs_snapshot:
		_clear()
		return
	var view := get_viewport().get_visible_rect().size
	if view.x <= 0.0 or view.y <= 0.0:
		_clear()
		return
	var scale := _session.comfort.number("card_scale") / 100.0
	_unit = minf(scale * maxf(1.0, minf(view.x / 1536.0, view.y / 864.0)), maxf(0.8, minf(view.x / 300.0, view.y / 360.0)))
	var inner := Rect2(Vector2.ZERO, view).grow(-48.0 * _unit)
	var entries := _notice.waiting_entries(_session.focused_agent_key)
	for item: Dictionary in entries:
		var key := str(item.key)
		var desk := _binder.desk_for_agent(key)
		if not desk:
			continue
		var world_pos := desk.to_global(Vector3(0.0, 1.35, 0.0))
		var local := _camera.to_local(world_pos)
		var in_front := local.z < -0.05
		var dir := Vector2.ZERO
		if in_front:
			var projected := _camera.unproject_position(world_pos)
			if inner.has_point(projected):
				continue
			dir = projected - view * 0.5
		else:
			dir = Vector2(local.x, -local.y)
		if dir.length_squared() < 0.0001:
			dir = Vector2.RIGHT
		else:
			dir = dir.normalized()
		var row: Dictionary = _session.mirror.agents.get(key, {})
		target_key = key
		direction = dir
		var priority: int = item.priority
		_accent = Notice.ACCENTS[priority]
		_label.text = Board._short(Board.agent_label(row), 12)
		_place(view)
		show()
		return
	_clear()


func _clear() -> void:
	target_key = ""
	direction = Vector2.ZERO
	indicator_position = Vector2.ZERO
	hide()


func _place(view: Vector2) -> void:
	var pill_w := minf(124.0 * _unit, view.x * 0.4)
	var pill_h := roundf(34.0 * _unit)
	var pad_x := minf(pill_w * 0.5 + 28.0 * _unit, view.x * 0.32)
	var pad_y := minf(pill_h * 0.5 + 32.0 * _unit, view.y * 0.32)
	var bounds := Rect2(pad_x, pad_y, maxf(1.0, view.x - 2.0 * pad_x), maxf(1.0, view.y - 2.0 * pad_y))
	var half := bounds.size * 0.5
	var t := minf(half.x / maxf(absf(direction.x), 0.0001), half.y / maxf(absf(direction.y), 0.0001))
	indicator_position = (bounds.get_center() + direction * t).round()
	if _notice.visible and indicator_position.x > view.x - 260.0 * _unit and indicator_position.y < 130.0 * _unit:
		indicator_position.y = minf(view.y - pad_y, roundf(136.0 * _unit))
	_pill.size = Vector2(pill_w, pill_h).round()
	_pill.position = (indicator_position - _pill.size * 0.5).round()
	_box.border_color = Color(_accent, 0.85)
	_box.set_corner_radius_all(roundi(17.0 * _unit))
	_box.shadow_size = roundi(6.0 * _unit)
	_label.add_theme_font_size_override("font_size", roundi(13.0 * _unit))
	_label.position = Vector2(12.0 * _unit, 0.0).round()
	_label.size = Vector2(maxf(1.0, _pill.size.x - 24.0 * _unit), _pill.size.y).round()
	_pill.queue_redraw()


func _draw_pill() -> void:
	_pill.draw_style_box(_box, Rect2(Vector2.ZERO, _pill.size))
	var center := _pill.size * 0.5
	var edge := Vector2(center.x + direction.x * (center.x + 11.0 * _unit),
		center.y + direction.y * (center.y + 11.0 * _unit))
	var perp := Vector2(-direction.y, direction.x)
	var tip := edge + direction * (8.0 * _unit)
	var base := edge - direction * (4.0 * _unit)
	var wing := perp * (7.5 * _unit)
	_pill.draw_colored_polygon(PackedVector2Array([tip, base + wing, base - wing]), _accent)
