extends Control

signal scroll(lines: int)

# A window onto the desk's existing pixels. Never change the host geometry.
const View = preload("terminal_view.gd")
const MIN_FIT_CELL_WIDTH := 6.5
var _overlay := View.Crop.new()
var window: Rect2i:
	get: return _overlay.window
var footer_rows: int:
	get: return _overlay.footer_rows
var cell_width := 0.0
var open_url: Callable = func(url: String) -> Error: return OS.shell_open(url)
var _view: View
var _suspended := false
var _fit := false
var _unfit := false
var _zoom := 0
var _footer := 0
var _requested_grid := Vector2i.ZERO
var _hovered_link: Dictionary = {}
var _has_pointer := false
var _pointer_pos := Vector2.ZERO
var _cursor_is_hand := false


func setup(view: View, font_size: int) -> void:
	_view = view
	_footer = font_size * 2
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	resized.connect(refresh)
	view.painted.connect(refresh)
	hide()


func suspend(active: bool) -> void:
	if active and visible:
		_suspended = true
		clear_hover()
		hide()
	elif not active and _suspended:
		_suspended = false
		show()
		refresh()


func close() -> void:
	clear_hover()
	_overlay = View.Crop.new()
	_suspended = false
	_fit = false
	_unfit = false
	_zoom = 0
	_requested_grid = Vector2i.ZERO
	hide()


func toggle() -> void:
	clear_hover()
	_suspended = false
	visible = not visible
	_fit = false
	_unfit = false
	_zoom = 0
	_overlay.following = true
	refresh()


static func target_grid(area: Vector2, font_size: int) -> Vector2i:
	if area.x <= 0.0 or area.y <= 0.0 or font_size <= 0:
		return Vector2i.ZERO
	var cw := float(font_size) * 0.6
	var ch := cw * 2.0
	var cols := clampi(floori(area.x / cw) - 2, 40, 500)
	var rows := clampi(floori(area.y / ch), 12, 200)
	if cols * rows > 50000:
		rows = maxi(12, 50000 / cols)
	return Vector2i(cols, rows)


func content_area() -> Vector2:
	var vp := size if (size.x > 0.0 and size.y > 0.0) else (get_viewport_rect().size if is_inside_tree() else Vector2.ZERO)
	return Vector2(vp.x, maxf(vp.y - _footer, 0.0))


func desired_grid(font_size: int) -> Vector2i:
	return target_grid(content_area(), font_size)


func set_requested_grid(grid: Vector2i) -> void:
	if _requested_grid == grid:
		return
	_requested_grid = grid
	refresh()


# Matching geometry doesn't acknowledge a resize: an older grid can still arrive.
func _requested_pitch(area: Vector2) -> float:
	if not _view or _view.grid_fixed or _requested_grid == Vector2i.ZERO or area.x <= 0.0 or area.y <= 0.0:
		return 0.0
	return fit_cell_width(area, _requested_grid)


func _can_auto_fit(area: Vector2, pitch: float) -> bool:
	if pitch > 0.0:
		# Keep the exact fit for a matching grid rather than rounding its span down.
		return _view.grid_size == _requested_grid and pitch >= MIN_FIT_CELL_WIDTH
	return _auto_fit_unrequested_grid(area)


func _auto_fit_unrequested_grid(_area: Vector2) -> bool:
	return false


func fit() -> void:
	var area := content_area()
	if _zoom == 0 and not _fit and _can_auto_fit(area, _requested_pitch(area)):
		_unfit = not _unfit
		_overlay.following = true
		refresh()
		return
	_unfit = false
	_fit = not _fit
	_zoom = 0
	_overlay.following = true
	refresh()


func zoom(direction: int) -> void:
	_unfit = false
	if not visible:
		_view.frame_monitor(direction)
		return
	_fit = false
	_zoom = clampi(_zoom + direction, -4, 8)
	refresh()


func follow() -> void:
	_overlay.following = true
	_view.monitor.following = true
	_view.frame_monitor()
	refresh()


func _set_link_cursor(pointing: bool) -> void:
	if _cursor_is_hand == pointing:
		return
	_cursor_is_hand = pointing
	if DisplayServer.get_name() == "headless":
		return
	Input.set_default_cursor_shape(Input.CURSOR_POINTING_HAND if pointing else Input.CURSOR_ARROW)


func _update_link_hover(next_link: Dictionary) -> void:
	var changed := _hovered_link != next_link
	_hovered_link = next_link
	_set_link_cursor(not _hovered_link.is_empty())
	if changed:
		queue_redraw()


func clear_hover() -> void:
	_has_pointer = false
	var had_link := not _hovered_link.is_empty()
	_hovered_link = {}
	_set_link_cursor(false)
	if had_link:
		queue_redraw()


func link_at_point(pos: Vector2) -> Dictionary:
	if not _view or not visible:
		return {}
	var cell := cell_hit(pos)
	if cell.x < 0 or cell.y < 0:
		return {}
	return _view.link_at(cell)


func track_hover(pos: Vector2) -> void:
	if not visible:
		clear_hover()
		return
	_has_pointer = true
	_pointer_pos = pos
	_update_link_hover(link_at_point(pos))


func _try_open_link(pos: Vector2) -> bool:
	var link := link_at_point(pos)
	if link.is_empty():
		return false
	var url: String = str(link.get("url", ""))
	if not View.safe_url(url) or not open_url.is_valid():
		return false
	open_url.call(url)
	return true


func handle(event: InputEvent) -> bool:
	if event is InputEventMouseMotion:
		if visible:
			track_hover((event as InputEventMouseMotion).position)
		return false
	var mouse := event as InputEventMouseButton
	if mouse and visible and mouse.pressed and mouse.button_index == MOUSE_BUTTON_LEFT \
			and mouse.get_modifiers_mask() == 0:
		if _try_open_link(mouse.position):
			return true
	if mouse and mouse.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		if mouse.pressed:
			var direction := 1 if mouse.button_index == MOUSE_BUTTON_WHEEL_UP else -1
			if mouse.ctrl_pressed:
				zoom(direction)
			else:
				_pan(3 * direction, mouse.shift_pressed)
		return true
	var key := event as InputEventKey
	if not key or not key.pressed or key.meta_pressed:
		return false
	if visible and key.keycode == KEY_0 and key.ctrl_pressed:
		if not key.echo:
			fit()
	elif key.shift_pressed and key.keycode in [KEY_PAGEUP, KEY_PAGEDOWN]:
		var page := maxi(1, (window.size.y if visible else _view.monitor.window.size.y) - 1)
		_pan(page if key.keycode == KEY_PAGEUP else -page)
	elif key.shift_pressed and key.keycode == KEY_END:
		follow()
		scroll.emit(0)
	else:
		return false
	return true


func _pan(lines: int, horizontal := false) -> void:
	var crop := _overlay if visible else _view.monitor
	if _view.grid_size == Vector2i.ZERO:
		if not horizontal:
			scroll.emit(lines)
		return
	# Pan retained rows first in either direction. The host can clamp or ignore
	# overflow, so a request is never evidence of how far history moved.
	var before := crop.window.position
	var delta := Vector2i.RIGHT * lines if horizontal else Vector2i.UP * lines
	crop.window.position = (before + delta).maxi(0).min(_view.grid_size - crop.window.size)
	crop.following = false
	if visible:
		refresh()
	else:
		_view.frame_monitor()
	var remaining := lines + crop.window.position.y - before.y
	if not horizontal and remaining:
		scroll.emit(remaining)


func _layout_overlay() -> void:
	var area := content_area()
	var pitch := 0.0
	var use_fit := _fit
	if _zoom == 0 and not _fit and not _unfit:
		pitch = _requested_pitch(area)
		use_fit = _can_auto_fit(area, pitch)
		if pitch > 0.0:
			pitch = maxf(MIN_FIT_CELL_WIDTH, pitch)
	cell_width = layout_crop(_view, _overlay, area, use_fit, _zoom, pitch)


static func fit_cell_width(area: Vector2, grid: Vector2i) -> float:
	return minf(area.x / (grid.x + 2), area.y / (grid.y * 2))


static func layout_crop(view: View, crop: View.Crop, area: Vector2, fit_all: bool, zoom_level: int, pitch := 0.0) -> float:
	var grid := view.grid_size
	if grid == Vector2i.ZERO or area.x <= 0.0 or area.y <= 0.0:
		crop.footer_rows = 0
		return 0.0
	# The frame sets the pitch even when the entire real grid fits inside it.
	# Leave one cell at each edge for overhanging ink.
	var zoom_factor := clampf(pow(View.ZOOM_STEP, zoom_level), 0.5, 4.0)
	# On shallow windows leave room for a full footer and one body row
	# before zooming, whether or not a footer is currently painted.
	var min_rows := mini(grid.y, View.MAX_FOOTER_ROWS + 1)
	var columns := maxf(view.framing_cols, ceilf(area.x * min_rows * 2 / area.y)) / zoom_factor
	var span := grid
	var cw: float
	if fit_all:
		cw = fit_cell_width(area, grid)
	elif pitch > 0.0:
		cw = pitch
		span = Vector2i(clampi(floori(area.x / cw) - 2, 1, grid.x), clampi(floori(area.y / (cw * 2)), 1, grid.y))
	else:
		cw = minf(area.x / columns, area.y / 2)
		span = Vector2i(clampi(floori(columns) - 2, 1, grid.x),
			clampi(floori(area.y / (cw * 2)), 1, grid.y))
	view.layout(crop, span, not fit_all and zoom_level == 0)
	return cw


static func source_rect(view: View, crop: View.Crop) -> Rect2:
	var win := crop.window
	var src := view.source(win)
	var pad := view.cell_size.x
	return src.grow_individual(pad if win.position.x == 0 else 0, 0,
		pad if win.end.x == view.grid_size.x else 0, 0)


static func draw_crop(canvas: CanvasItem, view: View, crop: View.Crop, cw: float, area: Rect2, tint := Color.WHITE) -> Rect2:
	if view.grid_size == Vector2i.ZERO or cw <= 0.0 or not area.has_area():
		return Rect2()
	var source := source_rect(view, crop)
	var extent := source.size * (cw / view.cell_size.x)
	var target := Rect2(area.position + (area.size - extent) * 0.5, extent)
	var total := target
	var tex := view.get_texture()
	if crop.footer_rows:
		var height := crop.footer_rows * view.cell_size.y
		var drawn := crop.footer_rows * cw * 2
		source.size.y -= height
		target.size.y -= drawn
		canvas.draw_texture_rect_region(tex, target, source, tint)
		target.position.y = target.end.y
		target.size.y = drawn
		source.position.y = source.end.y + (view.grid_size.y - crop.window.end.y) * view.cell_size.y
		source.size.y = height
	canvas.draw_texture_rect_region(tex, target, source, tint)
	return total


static func crop_cell_at(view: View, crop: View.Crop, cw: float, area: Rect2, point: Vector2) -> Vector2i:
	if not view or view.grid_size == Vector2i.ZERO or cw <= 0.0 or not area.has_area() or view.cell_size.x <= 0:
		return Vector2i.ZERO
	var win := crop.window
	if win.size.x <= 0 or win.size.y <= 0:
		return Vector2i.ZERO
	var src := source_rect(view, crop)
	var extent := src.size * (cw / view.cell_size.x)
	var target_pos := area.position + (area.size - extent) * 0.5
	var left_pad := cw if win.position.x == 0 else 0.0
	var local_col := clampi(floori((point.x - (target_pos.x + left_pad)) / cw), 0, win.size.x - 1)
	var local_row := clampi(floori((point.y - target_pos.y) / (cw * 2.0)), 0, win.size.y - 1)
	var col := clampi(win.position.x + local_col, 0, view.grid_size.x - 1)
	var row: int
	if crop.footer_rows > 0 and local_row >= win.size.y - crop.footer_rows:
		row = view.grid_size.y - (win.size.y - local_row)
	else:
		row = win.position.y + local_row
	return Vector2i(col, clampi(row, 0, view.grid_size.y - 1))


static func crop_cell_hit(view: View, crop: View.Crop, cw: float, area: Rect2, point: Vector2) -> Vector2i:
	if not view or view.grid_size == Vector2i.ZERO or cw <= 0.0 or not area.has_area() or view.cell_size.x <= 0:
		return Vector2i(-1, -1)
	if not area.has_point(point):
		return Vector2i(-1, -1)
	var win := crop.window
	if win.size.x <= 0 or win.size.y <= 0:
		return Vector2i(-1, -1)
	var src := source_rect(view, crop)
	var extent := src.size * (cw / view.cell_size.x)
	var target_pos := area.position + (area.size - extent) * 0.5
	var left_pad := cw if win.position.x == 0 else 0.0
	var local_col := floori((point.x - (target_pos.x + left_pad)) / cw)
	var local_row := floori((point.y - target_pos.y) / (cw * 2.0))
	if local_col < 0 or local_col >= win.size.x or local_row < 0 or local_row >= win.size.y:
		return Vector2i(-1, -1)
	var col := win.position.x + local_col
	var row: int
	if crop.footer_rows > 0 and local_row >= win.size.y - crop.footer_rows:
		row = view.grid_size.y - (win.size.y - local_row)
	else:
		row = win.position.y + local_row
	if col < 0 or col >= view.grid_size.x or row < 0 or row >= view.grid_size.y:
		return Vector2i(-1, -1)
	return Vector2i(col, row)


static func _span_underline_color(view: View, row: int, col: int, alpha: float) -> Color:
	var color := View.INK
	if row >= 0 and row < view._lines.size():
		var data := view._lines[row].data
		if data and col >= 0 and col < data.cell_fg.size():
			color = data.cell_fg[col]
	return Color(color.r, color.g, color.b, color.a * alpha)


static func draw_link_underline(canvas: CanvasItem, view: View, crop: View.Crop, cw: float, area: Rect2,
		link: Dictionary, alpha := 1.0) -> void:
	if link.is_empty() or not view or view.grid_size == Vector2i.ZERO or cw <= 0.0 or not area.has_area() or view.cell_size.x <= 0:
		return
	var win := crop.window
	if win.size.x <= 0 or win.size.y <= 0:
		return
	var spans: Array = link.get("spans", [])
	if spans.is_empty():
		return
	var src := source_rect(view, crop)
	var extent := src.size * (cw / view.cell_size.x)
	var target_pos := area.position + (area.size - extent) * 0.5
	var left_pad := cw if win.position.x == 0 else 0.0
	var ch := cw * 2.0
	var body_rows := win.size.y - crop.footer_rows
	var footer_start_row := view.grid_size.y - crop.footer_rows
	var thickness := maxf(1.0, roundf(ch * 0.07))
	var y_off := ch - thickness - maxf(1.0, floorf(ch * 0.06))
	for raw_span: Variant in spans:
		var span: Dictionary = raw_span
		var row: int = span.row
		var local_row := -1
		if row >= win.position.y and row < win.position.y + body_rows:
			local_row = row - win.position.y
		elif crop.footer_rows > 0 and row >= footer_start_row and row < view.grid_size.y:
			local_row = body_rows + (row - footer_start_row)
		if local_row < 0:
			continue
		var s_start: int = span.start
		var s_end: int = span.end
		var vis_start := maxi(s_start, win.position.x)
		var vis_end := mini(s_end, win.end.x)
		if vis_end <= vis_start:
			continue
		var x0 := target_pos.x + left_pad + (vis_start - win.position.x) * cw
		var x1 := target_pos.x + left_pad + (vis_end - win.position.x) * cw
		var y := target_pos.y + local_row * ch + y_off
		canvas.draw_rect(Rect2(x0, y, x1 - x0, thickness), _span_underline_color(view, row, vis_start, alpha))


func cell_at(point: Vector2) -> Vector2i:
	return crop_cell_at(_view, _overlay, cell_width, Rect2(Vector2.ZERO, size - Vector2(0, _footer)), point)


func cell_hit(point: Vector2) -> Vector2i:
	return crop_cell_hit(_view, _overlay, cell_width, Rect2(Vector2.ZERO, size - Vector2(0, _footer)), point)


func refresh() -> void:
	if not visible:
		return
	queue_redraw()
	_layout_overlay()
	if _has_pointer:
		_update_link_hover(link_at_point(_pointer_pos))


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), _view.paper)
	var area := Rect2(Vector2.ZERO, size - Vector2(0, _footer))
	draw_crop(self, _view, _overlay, cell_width, area)
	if not _hovered_link.is_empty():
		draw_link_underline(self, _view, _overlay, cell_width, area, _hovered_link)


func _exit_tree() -> void:
	clear_hover()
