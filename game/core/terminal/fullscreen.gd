extends Control

signal scroll(lines: int)
signal selection_finished
## The player clicked a file on the agent's PC.
signal file_requested(path: String, line: int)

# A window onto the desk's existing pixels. Never change the host geometry.
const View = preload("terminal_view.gd")
const MIN_FIT_CELL_WIDTH := 6.5
const SELECTION_COLOR := Color(0.36, 0.56, 0.92, 0.38)
# Pointer travel, in pixels, that turns a click into a selection drag.
const DRAG_THRESHOLD := 4.0
const NO_CELL := Vector2i(-1, -1)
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
# Selection ends in grid cells, inclusive, for the grid size they were made on.
var _sel_from := NO_CELL
var _sel_to := NO_CELL
var _sel_grid := Vector2i.ZERO
var _press_cell := NO_CELL
var _press_pos := Vector2.ZERO
var _dragging := false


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
	# Match crop_cells integer pixel snapping so the grid fills the panel cleanly.
	var cw := maxf(1.0, floorf(float(font_size) * 0.6))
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
	if _dragging:
		next_link = {}
	var changed := _hovered_link != next_link
	_hovered_link = next_link
	_set_link_cursor(not _hovered_link.is_empty())
	if changed:
		queue_redraw()


func clear_hover() -> void:
	clear_selection()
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
	if link.has("path"):
		var path: String = link.path
		var line: int = link.get("line", 0)
		file_requested.emit(path, line)
		return true
	var url: String = str(link.get("url", ""))
	if not View.safe_url(url) or not open_url.is_valid():
		return false
	open_url.call(url)
	return true


func has_selection() -> bool:
	return _sel_grid != Vector2i.ZERO and _view and _view.grid_size == _sel_grid


func selected_text() -> String:
	return selection_text(_view, _sel_from, _sel_to) if has_selection() else ""


func clear_selection() -> void:
	_press_cell = NO_CELL
	_dragging = false
	if _sel_grid == Vector2i.ZERO:
		return
	_sel_grid = Vector2i.ZERO
	queue_redraw()


func _drop_stale_selection() -> void:
	if _sel_grid != Vector2i.ZERO and not has_selection():
		clear_selection()


# Returns whether the motion belongs to a press on the terminal cells.
func _drag_selection(motion: InputEventMouseMotion) -> bool:
	if _press_cell == NO_CELL:
		return false
	if (motion.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
		_press_cell = NO_CELL
		_dragging = false
		return false
	if not _dragging and motion.position.distance_to(_press_pos) < DRAG_THRESHOLD:
		return true
	if not _dragging:
		_dragging = true
		_update_link_hover({})
	_sel_from = _press_cell
	_sel_to = cell_at(motion.position)
	_sel_grid = _view.grid_size
	queue_redraw()
	return true


# A plain press on the cells may start a drag; a release that never dragged is
# a click, which opens a link. Only link presses are consumed, so a click on
# the cells still reaches the desk.
func _handle_left_button(mouse: InputEventMouseButton) -> bool:
	if mouse.pressed:
		if mouse.get_modifiers_mask() != 0:
			return false
		clear_selection()
		var cell := cell_hit(mouse.position)
		if cell == NO_CELL:
			return false
		_press_cell = cell
		_press_pos = mouse.position
		return not link_at_point(mouse.position).is_empty()
	if _press_cell == NO_CELL:
		return false
	if mouse.canceled:
		clear_selection()
		return true
	var dragged := _dragging
	_press_cell = NO_CELL
	_dragging = false
	if dragged:
		track_hover(mouse.position)
		selection_finished.emit()
	else:
		_try_open_link(mouse.position)
	return true


func handle(event: InputEvent) -> bool:
	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		if visible and not _drag_selection(motion):
			track_hover(motion.position)
		return false
	var mouse := event as InputEventMouseButton
	if mouse and visible and mouse.button_index == MOUSE_BUTTON_LEFT:
		return _handle_left_button(mouse)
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


# Where the crop's first window cell sits, and the size of every cell. Steady
# crops snap both to whole pixels so glyphs land 1:1 on screen pixels; `scale`
# shrinks that steady layout around the area's center while a panel animates.
static func crop_cells(view: View, crop: View.Crop, cw: float, area: Rect2, scale := 1.0) -> Rect2:
	var win := crop.window
	var pad_left := 1 if win.position.x == 0 else 0
	# Leave one cell at each edge of the grid for overhanging ink.
	var cols := win.size.x + pad_left + (1 if win.end.x == view.grid_size.x else 0)
	var cell := Vector2(1, 2) * maxf(1.0, floorf(cw + 0.001)) * scale
	var origin := area.position + (area.size - cell * Vector2(cols, win.size.y)) * 0.5
	if scale == 1.0:
		origin = origin.floor()
	return Rect2(origin + Vector2(pad_left * cell.x, 0), cell)


# The grid row shown on each window row, top to bottom, ending with any
# detached footer taken from the bottom of the grid.
static func crop_rows(view: View, crop: View.Crop) -> PackedInt32Array:
	var rows := PackedInt32Array()
	var win := crop.window
	for local in win.size.y:
		rows.append(_crop_row(view, crop, local))
	return rows


static func _crop_row(view: View, crop: View.Crop, local_row: int) -> int:
	if crop.footer_rows > 0 and local_row >= crop.window.size.y - crop.footer_rows:
		return view.grid_size.y - (crop.window.size.y - local_row)
	return crop.window.position.y + local_row


static func _can_map(view: View, crop: View.Crop, cw: float, area: Rect2) -> bool:
	return view and view.grid_size != Vector2i.ZERO and cw > 0.0 and area.has_area() \
		and crop.window.size.x > 0 and crop.window.size.y > 0


static func crop_images(view: View, crop: View.Crop) -> Array[Dictionary]:
	var body := Rect2(crop.window)
	body.size.y -= crop.footer_rows
	var footer := Rect2(body.position.x, view.grid_size.y - crop.footer_rows, body.size.x, crop.footer_rows)
	return view.image_regions(body, footer)


static func draw_crop(canvas: CanvasItem, view: View, crop: View.Crop, cw: float, area: Rect2, tint := Color.WHITE,
		scale := 1.0) -> void:
	if not _can_map(view, crop, cw, area):
		return
	var cells := crop_cells(view, crop, cw, area, scale)
	var rows := []
	var carets := []
	for row in crop_rows(view, crop):
		rows.append(view.row_data(row))
		carets.append(view.row_caret(row))
	draw_rows(canvas, view.native_pen(roundi(cells.size.x / scale)), cells, crop.window, rows, carets, tint, crop_images(view, crop))


# Draw compiled rows top to bottom with the shared row drawer. `cells` is in
# screen space and may be scaled from the pen's own cell size.
static func draw_rows(canvas: CanvasItem, pen: View.Pen, cells: Rect2, win: Rect2i, rows: Array, carets: Array,
		tint := Color.WHITE, images: Array[Dictionary] = []) -> void:
	var scale := cells.size.x / pen.cell.x
	var cols := Vector2i(win.position.x, win.end.x)
	var split := false
	if not images.is_empty():
		View.draw_images(canvas, cells, images, 0, tint)
		for image in images:
			if image.layer == 1:
				split = true
				break
	if split:
		for local in rows.size():
			var data: View.CompiledRow = rows[local]
			if not data:
				continue
			var origin := cells.position + Vector2(-win.position.x * cells.size.x, local * cells.size.y)
			pen.draw_background(canvas, Transform2D(0.0, Vector2(scale, scale), 0.0, origin), data, cols, tint)
		canvas.draw_set_transform_matrix(Transform2D.IDENTITY)
		View.draw_images(canvas, cells, images, 1, tint)
	for local in rows.size():
		var data: View.CompiledRow = rows[local]
		if not data:
			continue
		var origin := cells.position + Vector2(-win.position.x * cells.size.x, local * cells.size.y)
		var caret: Dictionary = carets[local]
		pen.draw_row(canvas, Transform2D(0.0, Vector2(scale, scale), 0.0, origin), data, caret, cols, tint, split)
	if not images.is_empty():
		View.draw_images(canvas, cells, images, 2, tint)


# Status notices have no grid; draw them centered like the monitor does.
static func draw_notice(canvas: CanvasItem, view: View, text: String, area: Rect2, tint := Color.WHITE) -> void:
	if text.is_empty() or not area.has_area():
		return
	var font: Font = view.native_fonts()[0]
	# The monitor letters a 1920-pixel-wide raster at 40 pixels.
	var width := minf(area.size.x, area.size.y * 16.0 / 9.0)
	var font_size := maxi(8, roundi(40.0 * width / 1920.0))
	var lines := text.split("\n").size()
	var top := area.get_center().y - lines * font.get_height(font_size) * 0.5
	var pos := Vector2(area.position.x, roundf(top + font.get_ascent(font_size)))
	canvas.draw_multiline_string(font, pos, text, HORIZONTAL_ALIGNMENT_CENTER, area.size.x, font_size, -1,
		View.INK * tint)


static func crop_cell_at(view: View, crop: View.Crop, cw: float, area: Rect2, point: Vector2, scale := 1.0) -> Vector2i:
	if not _can_map(view, crop, cw, area):
		return Vector2i.ZERO
	var win := crop.window
	var cells := crop_cells(view, crop, cw, area, scale)
	var local := ((point - cells.position) / cells.size).floor()
	var local_col := clampi(int(local.x), 0, win.size.x - 1)
	var local_row := clampi(int(local.y), 0, win.size.y - 1)
	var col := clampi(win.position.x + local_col, 0, view.grid_size.x - 1)
	return Vector2i(col, clampi(_crop_row(view, crop, local_row), 0, view.grid_size.y - 1))


static func crop_cell_hit(view: View, crop: View.Crop, cw: float, area: Rect2, point: Vector2, scale := 1.0) -> Vector2i:
	if not _can_map(view, crop, cw, area) or not area.has_point(point):
		return Vector2i(-1, -1)
	var win := crop.window
	var cells := crop_cells(view, crop, cw, area, scale)
	var local := ((point - cells.position) / cells.size).floor()
	if local.x < 0 or local.x >= win.size.x or local.y < 0 or local.y >= win.size.y:
		return Vector2i(-1, -1)
	var col := win.position.x + int(local.x)
	var row := _crop_row(view, crop, int(local.y))
	if col < 0 or col >= view.grid_size.x or row < 0 or row >= view.grid_size.y:
		return Vector2i(-1, -1)
	return Vector2i(col, row)


# The first and last selected columns on one grid row, widened to whole wide
# characters, or an empty span when the row is outside the selection.
static func _selected_columns(view: View, row: int, from: Vector2i, to: Vector2i) -> Vector2i:
	if row < from.y or row > to.y:
		return Vector2i(0, -1)
	var first := from.x if row == from.y else 0
	var last := to.x if row == to.y else view.grid_size.x - 1
	var data := view.row_data(row)
	if data:
		var widths := data.cell_width
		while first > 0 and first < widths.size() and widths[first] == 0:
			first -= 1
		if last >= 0 and last < widths.size():
			last += maxi(widths[last] - 1, 0)
	return Vector2i(first, mini(last, view.grid_size.x - 1))


static func _ordered(a: Vector2i, b: Vector2i) -> Array[Vector2i]:
	if a.y < b.y or (a.y == b.y and a.x <= b.x):
		return [a, b]
	return [b, a]


# The text between two cells in either order, one line per grid row, without
# trailing blanks or the continuation half of wide characters.
static func selection_text(view: View, a: Vector2i, b: Vector2i) -> String:
	var ends := _ordered(a, b)
	var lines := PackedStringArray()
	for row in range(ends[0].y, ends[1].y + 1):
		var data := view.row_data(row)
		var line := ""
		if data:
			var span := _selected_columns(view, row, ends[0], ends[1])
			for col in range(span.x, mini(span.y + 1, data.cell_width.size())):
				if data.cell_width[col] == 0:
					continue
				var text := data.cell_text[col]
				line += text if not text.is_empty() else " "
		lines.append(line.rstrip(" "))
	return "\n".join(lines)


# The visible highlight for a selection, one rect per shown row, including
# detached footer rows, clipped to the window.
static func selection_rects(view: View, crop: View.Crop, cw: float, area: Rect2, a: Vector2i, b: Vector2i,
		scale := 1.0) -> Array[Rect2]:
	var out: Array[Rect2] = []
	if not _can_map(view, crop, cw, area):
		return out
	var ends := _ordered(a, b)
	var win := crop.window
	var cells := crop_cells(view, crop, cw, area, scale)
	var rows := crop_rows(view, crop)
	for local in rows.size():
		var span := _selected_columns(view, rows[local], ends[0], ends[1])
		var start := maxi(span.x, win.position.x)
		var end := mini(span.y + 1, win.end.x)
		if end > start:
			out.append(Rect2(cells.position + Vector2(start - win.position.x, local) * cells.size,
				Vector2(end - start, 1) * cells.size))
	return out


func _draw_selection(area: Rect2, alpha := 1.0, scale := 1.0) -> void:
	if not has_selection():
		return
	var color := Color(SELECTION_COLOR, SELECTION_COLOR.a * alpha)
	for rect in selection_rects(_view, _overlay, cell_width, area, _sel_from, _sel_to, scale):
		draw_rect(rect, color)


static func _span_underline_color(view: View, row: int, col: int, alpha: float) -> Color:
	var color := View.INK
	var data := view.row_data(row)
	if data and col >= 0 and col < data.cell_fg.size():
		color = data.cell_fg[col]
	return Color(color.r, color.g, color.b, color.a * alpha)


# The visible pieces of a link's underline, as [Rect2, Color] pairs.
static func link_underlines(view: View, crop: View.Crop, cw: float, area: Rect2, link: Dictionary, alpha := 1.0,
		scale := 1.0) -> Array:
	var out := []
	if link.is_empty() or not _can_map(view, crop, cw, area):
		return out
	var win := crop.window
	var cells := crop_cells(view, crop, cw, area, scale)
	var ch := cells.size.y
	var body_rows := win.size.y - crop.footer_rows
	var footer_start_row := view.grid_size.y - crop.footer_rows
	var thickness := maxf(1.0, roundf(ch * 0.07))
	var y_off := ch - thickness - maxf(1.0, floorf(ch * 0.06))
	for raw_span: Variant in link.get("spans", []):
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
		var x0 := cells.position.x + (vis_start - win.position.x) * cells.size.x
		var y := cells.position.y + local_row * ch + y_off
		out.append([Rect2(x0, y, (vis_end - vis_start) * cells.size.x, thickness),
			_span_underline_color(view, row, vis_start, alpha)])
	return out


static func draw_link_underline(canvas: CanvasItem, view: View, crop: View.Crop, cw: float, area: Rect2,
		link: Dictionary, alpha := 1.0, scale := 1.0) -> void:
	for line: Array in link_underlines(view, crop, cw, area, link, alpha, scale):
		var rect: Rect2 = line[0]
		var color: Color = line[1]
		canvas.draw_rect(rect, color)


func cell_at(point: Vector2) -> Vector2i:
	return crop_cell_at(_view, _overlay, cell_width, Rect2(Vector2.ZERO, size - Vector2(0, _footer)), point)


func cell_hit(point: Vector2) -> Vector2i:
	return crop_cell_hit(_view, _overlay, cell_width, Rect2(Vector2.ZERO, size - Vector2(0, _footer)), point)


func refresh() -> void:
	_drop_stale_selection()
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
	_draw_selection(area)
	if not _hovered_link.is_empty():
		draw_link_underline(self, _view, _overlay, cell_width, area, _hovered_link)


func _exit_tree() -> void:
	if _view and _view.painted.is_connected(refresh):
		_view.painted.disconnect(refresh)
	clear_hover()
