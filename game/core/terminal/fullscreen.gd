extends Control

signal scroll(lines: int)

# A window onto the desk's existing pixels. Never change the host geometry.
const View = preload("terminal_view.gd")
var _overlay := View.Crop.new()
var window: Rect2i:
	get: return _overlay.window
var footer_rows: int:
	get: return _overlay.footer_rows
var cell_width := 0.0
var _view: View
var _suspended := false
var _fit := false
var _zoom := 0
var _footer := 0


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
		hide()
	elif not active and _suspended:
		_suspended = false
		show()
		refresh()


func close() -> void:
	_overlay = View.Crop.new()
	_suspended = false
	hide()


func toggle() -> void:
	_suspended = false
	visible = not visible
	_fit = false
	_zoom = 0
	_overlay.following = true
	refresh()


func fit() -> void:
	_fit = not _fit
	_zoom = 0
	_overlay.following = true
	refresh()


func zoom(direction: int) -> void:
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


func handle(event: InputEvent) -> bool:
	var mouse := event as InputEventMouseButton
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


func refresh() -> void:
	if not visible:
		return
	queue_redraw()
	var grid := _view.grid_size
	var height := size.y - _footer
	if grid == Vector2i.ZERO or size.x <= 0 or height <= 0:
		_overlay.footer_rows = 0
		cell_width = 0
		return
	# The frame sets the pitch even when the entire real grid fits inside it.
	# Leave one cell at each edge for overhanging ink.
	var zoom_factor := clampf(pow(View.ZOOM_STEP, _zoom), 0.5, 4.0)
	# On shallow windows leave room for a full footer and one body row
	# before zooming, whether or not a footer is currently painted.
	var min_rows := mini(grid.y, View.MAX_FOOTER_ROWS + 1)
	var columns := maxf(_view.framing_cols, ceilf(size.x * min_rows * 2 / height)) / zoom_factor
	var span := grid
	if _fit:
		cell_width = minf(size.x / (grid.x + 2), height / (grid.y * 2))
	else:
		cell_width = minf(size.x / columns, height / 2)
		span = Vector2i(clampi(floori(columns) - 2, 1, grid.x),
			clampi(floori(height / (cell_width * 2)), 1, grid.y))
	_view.layout(_overlay, span, not _fit and _zoom == 0)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), _view.paper)
	if _view.grid_size == Vector2i.ZERO or cell_width <= 0:
		return
	var source := _view.source(window)
	var pad := _view.cell_size.x
	source = source.grow_individual(pad if window.position.x == 0 else 0, 0,
		pad if window.end.x == _view.grid_size.x else 0, 0)
	var area := size - Vector2(0, _footer)
	var extent := source.size * (cell_width / _view.cell_size.x)
	var target := Rect2((area - extent) * 0.5, extent)
	if footer_rows:
		var height := footer_rows * _view.cell_size.y
		var drawn := footer_rows * cell_width * 2
		source.size.y -= height
		target.size.y -= drawn
		draw_texture_rect_region(_view.get_texture(), target, source)
		target.position.y = target.end.y
		target.size.y = drawn
		source.position.y = source.end.y + (_view.grid_size.y - window.end.y) * _view.cell_size.y
		source.size.y = height
	draw_texture_rect_region(_view.get_texture(), target, source)
