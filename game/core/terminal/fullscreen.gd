extends Control

signal scroll(lines: int)

# A window onto the desk's existing pixels. Never change the host geometry.
const View = preload("terminal_view.gd")
var _overlay := View.Crop.new()
var window: Rect2i:
	get: return _overlay.window
var _history := 0
var _view: View
var _suspended := false
var _fit := false
var _zoom := 1.0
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
	_history = 0
	_suspended = false
	hide()


func toggle() -> void:
	_suspended = false
	visible = not visible
	_fit = false
	_zoom = 1
	_overlay.following = true
	refresh()


func fit() -> void:
	_fit = not _fit
	_zoom = 1
	_overlay.following = true
	refresh()


func zoom(direction: int) -> void:
	if not visible:
		_view.frame_monitor(direction)
		return
	_fit = false
	_zoom = clampf(_zoom * pow(1.2, direction), 0.5, 4)
	refresh()


func follow() -> void:
	_history = 0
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
	# Unwind requests beyond the top before moving down through retained rows.
	if not horizontal and lines < 0 and _history:
		var back := mini(_history, -lines)
		_history -= back
		scroll.emit(-back)
		lines += back
		if not lines:
			return
	var before := crop.window.position
	var delta := Vector2i.RIGHT * lines if horizontal else Vector2i.UP * lines
	crop.window.position = (before + delta).maxi(0).min(_view.grid_size - crop.window.size)
	crop.following = false
	if visible:
		queue_redraw()
	else:
		_view.frame_monitor()
	var remaining := lines + crop.window.position.y - before.y
	if not horizontal and remaining:
		_history += maxi(0, remaining)
		scroll.emit(remaining)


func refresh() -> void:
	if not visible:
		return
	queue_redraw()
	var grid := _view.grid_size
	if grid == Vector2i.ZERO or size.x <= 0:
		return
	var width := size.x / grid.x * _zoom
	var span := grid if _fit else Vector2i(clampi(roundi(size.x / width), 1, grid.x),
		clampi(floori((size.y - _footer) / (width * 2)), 1, grid.y))
	_overlay.layout(grid, span, _view.prompt())


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), View.PAPER)
	if _view.grid_size == Vector2i.ZERO:
		return
	var source := _view.source(window)
	var area := size - Vector2(0, _footer)
	var ratio := area / source.size
	var extent := source.size * minf(ratio.x, ratio.y)
	draw_texture_rect_region(_view.get_texture(), Rect2((area - extent) * 0.5, extent), source)
