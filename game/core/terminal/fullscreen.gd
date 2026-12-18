extends Control

# A window onto the desk's existing pixels. Never change the host geometry.
const View = preload("terminal_view.gd")
var window := Rect2i()
var _view: View
var _fit := false
var _zoom := 1.0
var _follow := true
var _footer := 0


func setup(view: View, font_size: int) -> void:
	_view = view
	_footer = font_size * 2
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	resized.connect(refresh)
	view.painted.connect(refresh)
	hide()


func toggle() -> void:
	visible = not visible
	_fit = false
	_zoom = 1
	follow()


func fit() -> void:
	_fit = not _fit
	_zoom = 1
	follow()


func zoom(direction: int) -> void:
	_fit = false
	_zoom = clampf(_zoom * pow(1.2, direction), 0.5, 4)
	refresh()


func follow() -> void:
	_follow = true
	refresh()


func pan(lines: int, horizontal := false) -> int:
	if not visible or _view.grid_size == Vector2i.ZERO:
		return lines
	var before := window.position
	var delta := Vector2i.RIGHT * lines if horizontal else Vector2i.UP * lines
	window.position = (before + delta).maxi(0).min(_view.grid_size - window.size)
	_follow = false
	queue_redraw()
	return 0 if horizontal else lines + window.position.y - before.y


func refresh() -> void:
	if not visible:
		return
	queue_redraw()
	var grid := _view.grid_size
	if grid == Vector2i.ZERO or size.x <= 0:
		return
	var width := size.x / grid.x * _zoom
	window.size = grid if _fit else Vector2i(clampi(roundi(size.x / width), 1, grid.x),
		clampi(floori((size.y - _footer) / (width * 2)), 1, grid.y))
	if _follow:
		var cursor := _view.cursor
		var point := Vector2i(0, grid.y)
		if cursor.get("visible", false):
			point.x = cursor.x
			point.y = cursor.y
		window.position = point - Vector2i(Vector2(window.size) * Vector2(0.5, 0.75))
	window.position = window.position.maxi(0).min(grid - window.size)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), View.PAPER)
	if _view.grid_size == Vector2i.ZERO:
		return
	var cell := _view.cell_size
	var origin := ((_view.size - cell * _view.grid_size) * 0.5).floor()
	var source := Rect2(origin + Vector2(window.position * cell), Vector2(window.size * cell))
	var area := size - Vector2(0, _footer)
	var ratio := area / source.size
	var extent := source.size * minf(ratio.x, ratio.y)
	draw_texture_rect_region(_view.get_texture(), Rect2((area - extent) * 0.5, extent), source)
