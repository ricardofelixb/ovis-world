extends Control

signal scroll(lines: int)

const View = preload("terminal_view.gd")
const Fullscreen = preload("fullscreen.gd")

enum State { CLOSED, OPENING, OPEN, FOLDING }

const WIDTH_RATIO := 0.88
const HEIGHT_RATIO := 0.86
const BEZEL := 12.0
const OPEN_SECONDS := 0.30
const FOLD_SECONDS := 0.26
const REDUCED_SECONDS := 0.12
const SCRIM_ALPHA := 0.42
const FALLBACK_SCALE := 0.92
const SCRIM_COLOR := Color(0.01, 0.03, 0.05, 1.0)
const BORDER_COLOR := Color(0.76, 0.67, 0.54, 0.28)
const SHADOW_COLOR := Color(0.0, 0.0, 0.0, 0.52)

var _overlay := View.Crop.new()
var window: Rect2i:
	get: return _overlay.window
var footer_rows: int:
	get: return _overlay.footer_rows
var cell_width := 0.0

var _view: View
var _frame := StyleBoxFlat.new()
var _state := State.CLOSED
var _suspended := false
var _yielded := false
var _fit := false
var _zoom := 0
var _reduced := false
var _anim_time := 0.0
var _anim_duration := 0.0
var _from_rect := Rect2()
var _current_rect := Rect2()
var _last_monitor_rect := Rect2()
var _scrim_alpha := 0.0
var _panel_alpha := 0.0
var _fold_snapshot: ImageTexture
var _fold_paper := View.PAPER
var _fold_content_uv := Rect2(Vector2.ZERO, Vector2.ONE)


func setup(view: View, _font_size := 18) -> void:
	_view = view
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_frame.bg_color = View.PAPER
	_frame.border_color = BORDER_COLOR
	_frame.set_border_width_all(1)
	_frame.set_corner_radius_all(10)
	_frame.shadow_color = SHADOW_COLOR
	_frame.shadow_size = 22
	_frame.shadow_offset = Vector2(0, 8)
	_frame.anti_aliasing = true
	resized.connect(_on_resized)
	view.painted.connect(refresh)
	hide()


func is_active() -> bool:
	return _state == State.OPENING or _state == State.OPEN


func is_folding() -> bool:
	return _state == State.FOLDING


func current_rect() -> Rect2:
	return _current_rect


func panel_alpha() -> float:
	return _panel_alpha


func has_snapshot() -> bool:
	return _fold_snapshot != null


func _viewport_size() -> Vector2:
	if size.x > 0.0 and size.y > 0.0:
		return size
	return get_viewport_rect().size if is_inside_tree() else Vector2.ZERO


func target_rect() -> Rect2:
	var vp := _viewport_size()
	if vp.x <= 0.0 or vp.y <= 0.0:
		return Rect2()
	var w := roundf(vp.x * WIDTH_RATIO)
	var h := roundf(vp.y * HEIGHT_RATIO)
	return Rect2(((vp - Vector2(w, h)) * 0.5).round(), Vector2(w, h))


func _inner_rect(frame: Rect2) -> Rect2:
	var dest := target_rect()
	var sx := clampf(frame.size.x / maxf(dest.size.x, 1.0), 0.15, 1.0)
	var sy := clampf(frame.size.y / maxf(dest.size.y, 1.0), 0.15, 1.0)
	var pad := Vector2(BEZEL * sx, BEZEL * sy)
	var inner := frame.grow_individual(-pad.x, -pad.y, -pad.x, -pad.y)
	return inner if inner.size.x > 0.0 and inner.size.y > 0.0 else frame


func contains_point(pos: Vector2) -> bool:
	return visible and is_active() and _current_rect.has_point(pos)


func open_from_monitor(reduced_motion: bool) -> void:
	_clear_snapshot()
	_overlay = View.Crop.new()
	_fit = false
	_zoom = 0
	_suspended = false
	_reduced = reduced_motion
	var dest := target_rect()
	if reduced_motion:
		_from_rect = dest
		_current_rect = dest
		_anim_duration = REDUCED_SECONDS
		_panel_alpha = 0.0
	else:
		var mrect := _view.monitor_rect() if _view else Rect2()
		if mrect.has_area():
			_from_rect = mrect
			_last_monitor_rect = mrect
		else:
			_from_rect = _scaled_center(dest, FALLBACK_SCALE)
		_current_rect = _from_rect
		_anim_duration = OPEN_SECONDS
		_panel_alpha = 0.0
	_anim_time = 0.0
	_scrim_alpha = 0.0
	_state = State.OPENING
	_sync_visibility()
	refresh()


func fold_to_monitor(reduced_motion: bool) -> void:
	if _state == State.CLOSED or _state == State.FOLDING:
		return
	if _fold_snapshot == null:
		_capture_snapshot()
	elif _view:
		_fold_paper = _view.paper
	_from_rect = _current_rect if _current_rect.has_area() else target_rect()
	var mrect := _view.monitor_rect() if _view else Rect2()
	if mrect.has_area():
		_last_monitor_rect = mrect
	_reduced = reduced_motion
	_anim_time = 0.0
	_anim_duration = REDUCED_SECONDS if reduced_motion else FOLD_SECONDS
	_suspended = false
	_yielded = false
	_state = State.FOLDING
	_sync_visibility()
	queue_redraw()


func close() -> void:
	_clear_snapshot()
	_overlay = View.Crop.new()
	_state = State.CLOSED
	_suspended = false
	_yielded = false
	_fit = false
	_zoom = 0
	cell_width = 0.0
	_anim_time = 0.0
	_anim_duration = 0.0
	_from_rect = Rect2()
	_current_rect = Rect2()
	_scrim_alpha = 0.0
	_panel_alpha = 0.0
	hide()


func suspend(active: bool) -> void:
	if active:
		if _state == State.FOLDING:
			close()
			return
		if is_active():
			_suspended = true
			_sync_visibility()
	elif _suspended:
		_suspended = false
		_sync_visibility()
		if visible:
			refresh()


func set_yielded(active: bool) -> void:
	if _yielded == active:
		return
	_yielded = active
	_sync_visibility()
	if visible:
		refresh()


func _sync_visibility() -> void:
	visible = _state == State.FOLDING or (is_active() and not _suspended and not _yielded)


func fit() -> void:
	_fit = not _fit
	_zoom = 0
	_overlay.following = true
	refresh()


func zoom(direction: int) -> void:
	if not is_active():
		return
	_fit = false
	_zoom = clampi(_zoom + direction, -4, 8)
	refresh()


func follow() -> void:
	_overlay.following = true
	if _view:
		_view.monitor.following = true
		_view.frame_monitor()
	refresh()


func handle(event: InputEvent) -> bool:
	if not visible or not is_active():
		return false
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
	if key.keycode == KEY_0 and key.ctrl_pressed:
		if not key.echo:
			fit()
	elif key.shift_pressed and key.keycode in [KEY_PAGEUP, KEY_PAGEDOWN]:
		var page := maxi(1, window.size.y - 1)
		_pan(page if key.keycode == KEY_PAGEUP else -page)
	elif key.shift_pressed and key.keycode == KEY_END:
		follow()
		scroll.emit(0)
	else:
		return false
	return true


func _pan(lines: int, horizontal := false) -> void:
	if not _view or _view.grid_size == Vector2i.ZERO:
		if not horizontal:
			scroll.emit(lines)
		return
	var before := _overlay.window.position
	var delta := Vector2i.RIGHT * lines if horizontal else Vector2i.UP * lines
	_overlay.window.position = (before + delta).maxi(0).min(_view.grid_size - _overlay.window.size)
	_overlay.following = false
	refresh()
	var remaining := lines + _overlay.window.position.y - before.y
	if not horizontal and remaining:
		scroll.emit(remaining)


func refresh() -> void:
	if not is_active() or not _view:
		return
	var inner := _inner_rect(target_rect())
	cell_width = Fullscreen.layout_crop(_view, _overlay, inner.size, _fit, _zoom)
	if visible:
		queue_redraw()


func _on_resized() -> void:
	if _state == State.OPEN or (_state == State.OPENING and _reduced):
		_current_rect = target_rect()
	refresh()


func _process(delta: float) -> void:
	if _state == State.OPENING or _state == State.FOLDING:
		advance(delta)


func advance(delta: float) -> void:
	if _state == State.OPENING:
		_anim_time = minf(_anim_time + maxf(delta, 0.0), _anim_duration)
		var t := 1.0 if _anim_duration <= 0.0 else clampf(_anim_time / _anim_duration, 0.0, 1.0)
		var dest := target_rect()
		if _reduced:
			_current_rect = dest
			_panel_alpha = t
			_scrim_alpha = t * SCRIM_ALPHA
		else:
			var eased := 1.0 - pow(1.0 - t, 3.0)
			_current_rect = _lerp_rect(_from_rect, dest, eased)
			_panel_alpha = clampf(t * 2.5, 0.0, 1.0)
			_scrim_alpha = eased * SCRIM_ALPHA
		if _anim_time >= _anim_duration:
			_state = State.OPEN
			_current_rect = dest
			_panel_alpha = 1.0
			_scrim_alpha = SCRIM_ALPHA
		queue_redraw()
	elif _state == State.FOLDING:
		_anim_time = minf(_anim_time + maxf(delta, 0.0), _anim_duration)
		var t := 1.0 if _anim_duration <= 0.0 else clampf(_anim_time / _anim_duration, 0.0, 1.0)
		if _reduced:
			_current_rect = _from_rect
			_panel_alpha = 1.0 - t
			_scrim_alpha = (1.0 - t) * SCRIM_ALPHA
		else:
			var eased := 4.0 * t * t * t if t < 0.5 else 1.0 - pow(-2.0 * t + 2.0, 3.0) * 0.5
			var live := _view.monitor_rect() if _view else Rect2()
			if live.has_area():
				_last_monitor_rect = live
			var dest := _last_monitor_rect if _last_monitor_rect.has_area() else _scaled_center(_from_rect, FALLBACK_SCALE)
			_current_rect = _lerp_rect(_from_rect, dest, eased)
			_scrim_alpha = (1.0 - eased) * SCRIM_ALPHA
			_panel_alpha = 1.0 - t * t
		if _anim_time >= _anim_duration:
			close()
		else:
			queue_redraw()


func _capture_snapshot() -> void:
	_clear_snapshot()
	if not _view:
		return
	_fold_paper = _view.paper
	if _view.grid_size == Vector2i.ZERO or _overlay.window.size == Vector2i.ZERO:
		return
	if DisplayServer.get_name() == "headless":
		return
	var tex := _view.get_texture()
	if not tex:
		return
	var image := tex.get_image()
	if image and not image.is_empty():
		capture_snapshot_from_image(image)


func capture_snapshot_from_image(image: Image) -> void:
	_clear_snapshot()
	if not image or image.is_empty() or not _view or _view.grid_size == Vector2i.ZERO or _overlay.window.size == Vector2i.ZERO:
		return
	_fold_paper = _view.paper
	var bounds := Rect2i(Vector2i.ZERO, image.get_size())
	var src := Fullscreen.source_rect(_view, _overlay)
	var inner := _inner_rect(target_rect())
	if cell_width > 0.0 and inner.has_area() and _view.cell_size.x > 0:
		var extent := src.size * (cell_width / _view.cell_size.x)
		var drawn := Rect2((inner.size - extent) * 0.5, extent)
		_fold_content_uv = Rect2(drawn.position / inner.size, drawn.size / inner.size)
	else:
		_fold_content_uv = Rect2(Vector2.ZERO, Vector2.ONE)
	if _overlay.footer_rows > 0:
		var fh := _overlay.footer_rows * _view.cell_size.y
		var body_src := Rect2(src.position, Vector2(src.size.x, src.size.y - fh))
		var foot_y := src.end.y - fh + (_view.grid_size.y - _overlay.window.end.y) * _view.cell_size.y
		var foot_src := Rect2(Vector2(src.position.x, foot_y), Vector2(src.size.x, fh))
		var b_rect := Rect2i(body_src.position.floor(), body_src.size.ceil()).intersection(bounds)
		var f_rect := Rect2i(foot_src.position.floor(), foot_src.size.ceil()).intersection(bounds)
		if b_rect.has_area() and f_rect.has_area():
			var composed := Image.create_empty(maxi(b_rect.size.x, f_rect.size.x),
				b_rect.size.y + f_rect.size.y, false, image.get_format())
			composed.blit_rect(image, b_rect, Vector2i.ZERO)
			composed.blit_rect(image, f_rect, Vector2i(0, b_rect.size.y))
			_fold_snapshot = ImageTexture.create_from_image(composed)
	else:
		var region := Rect2i(src.position.floor(), src.size.ceil()).intersection(bounds)
		if region.has_area():
			_fold_snapshot = ImageTexture.create_from_image(image.get_region(region))


func _clear_snapshot() -> void:
	_fold_snapshot = null


func _draw() -> void:
	var vp := _viewport_size()
	if _scrim_alpha > 0.001 and vp.x > 0.0 and vp.y > 0.0:
		draw_rect(Rect2(Vector2.ZERO, vp), Color(SCRIM_COLOR.r, SCRIM_COLOR.g, SCRIM_COLOR.b, _scrim_alpha))
	if _panel_alpha <= 0.001 or not _current_rect.has_area():
		return
	var paper := _fold_paper if _state == State.FOLDING else (_view.paper if _view else View.PAPER)
	_frame.bg_color = Color(paper.r, paper.g, paper.b, _panel_alpha)
	_frame.border_color = Color(BORDER_COLOR.r, BORDER_COLOR.g, BORDER_COLOR.b, BORDER_COLOR.a * _panel_alpha)
	_frame.shadow_color = Color(SHADOW_COLOR.r, SHADOW_COLOR.g, SHADOW_COLOR.b, SHADOW_COLOR.a * _panel_alpha)
	draw_style_box(_frame, _current_rect)
	var inner := _inner_rect(_current_rect)
	var tint := Color(1.0, 1.0, 1.0, _panel_alpha)
	if _state == State.FOLDING:
		if _fold_snapshot:
			var snap_rect := Rect2(inner.position + inner.size * _fold_content_uv.position,
				inner.size * _fold_content_uv.size)
			draw_texture_rect(_fold_snapshot, snap_rect, false, tint)
		return
	if not _view:
		return
	if _view.grid_size != Vector2i.ZERO and cell_width > 0.0:
		var target_inner := _inner_rect(target_rect())
		var scale := 1.0
		if _state == State.OPENING and target_inner.has_area():
			scale = minf(inner.size.x / target_inner.size.x, inner.size.y / target_inner.size.y)
		Fullscreen.draw_crop(self, _view, _overlay, cell_width * scale, inner, tint)
	elif not _view._notice.text.is_empty():
		var tex := _view.get_texture()
		if tex:
			var aspect := float(_view.size.x) / maxf(float(_view.size.y), 1.0)
			var w := minf(inner.size.x, inner.size.y * aspect)
			var h := w / aspect
			var dst := Rect2(inner.position + (inner.size - Vector2(w, h)) * 0.5, Vector2(w, h))
			draw_texture_rect(tex, dst, false, tint)


static func _lerp_rect(a: Rect2, b: Rect2, weight: float) -> Rect2:
	return Rect2(a.position.lerp(b.position, weight), a.size.lerp(b.size, weight))


static func _scaled_center(rect: Rect2, factor: float) -> Rect2:
	var sz := rect.size * factor
	return Rect2(rect.get_center() - sz * 0.5, sz)


func _exit_tree() -> void:
	_clear_snapshot()
