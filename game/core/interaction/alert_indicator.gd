extends CanvasLayer

const SessionState = preload("res://core/session.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const Notice = preload("lead_notice.gd")
const ARROW_TIP := 10.0
const ARROW_TAIL := 7.0
const ARROW_NOTCH := 3.0
const ARROW_WING := 8.0
const ARROW_RADIUS := 16.0
const EDGE_MARGIN := 22.0
const SHADOW_OFFSET := Vector2(0.0, 1.5)
const OUTLINE_COLOR := Color(UiTheme.INK, 0.85)

var target_key := ""
var direction := Vector2.ZERO
var indicator_position := Vector2.ZERO
var accent := Notice.ACCENTS[0]

var _session: SessionState
var _binder: Binder
var _notice: Notice
var _camera: Camera3D
var _unit := 1.0
var _indicator := Control.new()
var _drawn_dir := Vector2.ZERO
var _drawn_accent := Color.TRANSPARENT
var _drawn_unit := -1.0
var _drawn_size := Vector2.ZERO


func setup(session: SessionState, binder: Binder, notice: Notice, camera: Camera3D) -> void:
	_session = session
	_binder = binder
	_notice = notice
	_camera = camera
	layer = 2
	hide()
	_indicator.name = "Indicator"
	_indicator.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_indicator.focus_mode = Control.FOCUS_NONE
	_indicator.auto_translate_mode = AUTO_TRANSLATE_MODE_DISABLED
	add_child(_indicator)
	_indicator.draw.connect(_draw_indicator)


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
		target_key = key
		direction = dir
		var priority: int = item.priority
		accent = Notice.ACCENTS[priority]
		_place(view)
		show()
		return
	_clear()


func _clear() -> void:
	target_key = ""
	direction = Vector2.ZERO
	indicator_position = Vector2.ZERO
	hide()


static func indicator_size(unit: float) -> Vector2:
	var half := float(ceili(ARROW_RADIUS * unit))
	return Vector2(half * 2.0, half * 2.0)


func _place(view: Vector2) -> void:
	var box_size := indicator_size(_unit)
	var half_size := box_size * 0.5
	var margin := roundf(minf(minf(view.x, view.y) * 0.08, EDGE_MARGIN * _unit))
	var pad_x := minf(half_size.x + margin, view.x * 0.5)
	var pad_y := minf(half_size.y + margin, view.y * 0.5)
	var bounds := Rect2(pad_x, pad_y, maxf(0.0, view.x - 2.0 * pad_x), maxf(0.0, view.y - 2.0 * pad_y))
	var half := bounds.size * 0.5
	var t := minf(half.x / maxf(absf(direction.x), 0.0001), half.y / maxf(absf(direction.y), 0.0001))
	indicator_position = (bounds.get_center() + direction * t).round()
	if _notice.visible:
		var notice_rect := _notice.occupied_rect()
		if notice_rect.has_area():
			var gap := ceilf(8.0 * _unit)
			var rect := Rect2(indicator_position - half_size, box_size)
			if rect.intersects(notice_rect.grow(gap)):
				indicator_position.y = minf(floorf(view.y - pad_y),
					ceilf(notice_rect.end.y + half_size.y + gap))
	indicator_position.x = clampf(indicator_position.x, half_size.x, maxf(half_size.x, floorf(view.x - half_size.x)))
	indicator_position.y = clampf(indicator_position.y, half_size.y, maxf(half_size.y, floorf(view.y - half_size.y)))
	var next_pos := (indicator_position - half_size).round()
	if _indicator.size != box_size:
		_indicator.size = box_size
	if _indicator.position != next_pos:
		_indicator.position = next_pos
	if _drawn_accent != accent or not is_equal_approx(_drawn_unit, _unit) \
		or _drawn_size != box_size or _drawn_dir.distance_squared_to(direction) > 0.000004:
		_drawn_dir = direction
		_drawn_accent = accent
		_drawn_unit = _unit
		_drawn_size = box_size
		_indicator.queue_redraw()


static func arrow_polygon(rect_size: Vector2, dir: Vector2, unit: float, offset := Vector2.ZERO) -> PackedVector2Array:
	var d := dir.normalized() if dir.length_squared() > 0.0001 else Vector2.RIGHT
	var perp := Vector2(-d.y, d.x)
	var center := rect_size * 0.5 + offset
	var tip := center + d * (ARROW_TIP * unit)
	var rear := center - d * (ARROW_TAIL * unit)
	var notch := center - d * (ARROW_NOTCH * unit)
	var wing := perp * (ARROW_WING * unit)
	return PackedVector2Array([tip, rear + wing, notch, rear - wing])


static func _closed_loop(poly: PackedVector2Array) -> PackedVector2Array:
	var loop := poly.duplicate()
	if not poly.is_empty():
		loop.append(poly[0])
	return loop


func _draw_indicator() -> void:
	var poly := arrow_polygon(_indicator.size, direction, _unit)
	var shadow_poly := arrow_polygon(_indicator.size, direction, _unit, SHADOW_OFFSET * _unit)
	for halo: PackedVector2Array in Geometry2D.offset_polygon(shadow_poly, 2.2 * _unit, Geometry2D.JOIN_ROUND):
		_indicator.draw_colored_polygon(halo, UiTheme.SHADOW)
		_indicator.draw_polyline(_closed_loop(halo), Color(UiTheme.SHADOW, UiTheme.SHADOW.a * 0.6), 1.2 * _unit, true)
	for rim: PackedVector2Array in Geometry2D.offset_polygon(poly, 1.4 * _unit, Geometry2D.JOIN_MITER):
		_indicator.draw_colored_polygon(rim, OUTLINE_COLOR)
		_indicator.draw_polyline(_closed_loop(rim), OUTLINE_COLOR, 1.0 * _unit, true)
	_indicator.draw_colored_polygon(poly, accent)
	_indicator.draw_polyline(_closed_loop(poly), accent, 0.8 * _unit, true)
