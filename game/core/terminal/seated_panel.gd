extends "fullscreen.gd"

signal dismiss_requested

enum State { CLOSED, OPENING, OPEN, FOLDING }

const UiTheme = preload("res://core/ui/theme.gd")
const WIDTH_RATIO := 0.94
const HEIGHT_RATIO := 0.92
const BEZEL := 12.0
const DISMISS_SIZE := 22.0
const DISMISS_INSET := 5.0
const OPEN_SECONDS := 0.16
const FOLD_SECONDS := 0.14
const REDUCED_SECONDS := 0.07
const RESIZE_HOLD_SECONDS := 2.0
const RESIZE_HANDSHAKE_HOLD_SECONDS := 5.0
const SCRIM_ALPHA := 0.78
const FALLBACK_SCALE := 0.92
const SCRIM_COLOR := Color(0.01, 0.03, 0.05, 1.0)
const BORDER_COLOR := Color(0.76, 0.67, 0.54, 0.28)
const DARK_BORDER := Color(0.08, 0.11, 0.15, 0.42)
const SHADOW_COLOR := Color(0.0, 0.0, 0.0, 0.52)

var dismiss_enabled := false:
	set(value):
		if dismiss_enabled == value:
			return
		dismiss_enabled = value
		_dismiss_hovered = false
		if _has_pointer and visible and is_active():
			track_hover(_pointer_pos)
		queue_redraw()
var _dismiss_hovered := false
var _dismiss_pill := UiTheme.box(Color.TRANSPARENT)
var _frame := UiTheme.box(View.PAPER, BORDER_COLOR, 0, 1, 22, SHADOW_COLOR, UiTheme.CORNER_RADIUS, Vector2(0, 8))
var _state := State.CLOSED
var _yielded := false
var _reduced := false
var _anim_time := 0.0
var _anim_duration := 0.0
var _from_rect := Rect2()
var _current_rect := Rect2()
var _last_monitor_rect := Rect2()
var _scrim_alpha := 0.0
var _panel_alpha := 0.0
var _resize_hold_active := false
var _resize_pending_grant := false
var _resize_hold_elapsed := 0.0
var _fold_snapshot: ImageTexture
var _fold_paper := View.PAPER
var _fold_content_uv := Rect2(Vector2.ZERO, Vector2.ONE)
# Texture regions of the frozen view (body, then an optional footer).
var _fold_regions: Array[Rect2] = []


func setup(view: View, font_size: int) -> void:
	super.setup(view, font_size)
	UiTheme.apply(self)
	_frame.anti_aliasing = true
	_dismiss_pill.anti_aliasing = true


func is_active() -> bool:
	return _state == State.OPENING or _state == State.OPEN


func is_folding() -> bool:
	return _state == State.FOLDING


func _resize_hold_limit() -> float:
	return RESIZE_HANDSHAKE_HOLD_SECONDS if _resize_pending_grant else RESIZE_HOLD_SECONDS


func set_requested_grid(grid: Vector2i) -> void:
	if _requested_grid == grid:
		return
	_requested_grid = grid
	if _resize_pending_grant and is_active() and _view and not _view.grid_fixed \
			and _requested_grid != Vector2i.ZERO and _view.grid_size != _requested_grid \
			and _resize_hold_elapsed < RESIZE_HANDSHAKE_HOLD_SECONDS:
		_resize_hold_active = true
	refresh()


func set_resize_pending_grant(pending: bool) -> void:
	if _resize_pending_grant == pending:
		return
	_resize_pending_grant = pending
	if pending:
		_resize_hold_elapsed = 0.0
		if is_active() and _view and not _view.grid_fixed \
				and (_requested_grid == Vector2i.ZERO or _view.grid_size != _requested_grid):
			_resize_hold_active = true
	else:
		# Start the post-dispatch resize hold once companion grants input and sends resize to host.
		_resize_hold_elapsed = 0.0
		if _resize_hold_active and _view \
				and (_view.grid_fixed or (_requested_grid != Vector2i.ZERO and _view.grid_size == _requested_grid)):
			_resize_hold_active = false
	if visible:
		queue_redraw()


func is_awaiting_resize() -> bool:
	if not _resize_hold_active or not _view or _requested_grid == Vector2i.ZERO:
		return false
	if _view.grid_fixed or _fit or _unfit or _zoom != 0:
		return false
	if _view.grid_size == _requested_grid:
		return false
	return _resize_hold_elapsed < _resize_hold_limit()


func current_rect() -> Rect2:
	return _current_rect


func panel_alpha() -> float:
	return _panel_alpha


func has_snapshot() -> bool:
	return _fold_snapshot != null or not _fold_regions.is_empty()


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
	if not visible or not is_active():
		return false
	return _current_rect.has_point(pos) or (_state == State.OPENING and target_rect().has_point(pos))


func dismiss_rect() -> Rect2:
	if not dismiss_enabled or _state != State.OPEN or not visible or not _current_rect.has_area():
		return Rect2()
	return Rect2(
		Vector2(_current_rect.end.x - DISMISS_INSET - DISMISS_SIZE, _current_rect.position.y + DISMISS_INSET),
		Vector2(DISMISS_SIZE, DISMISS_SIZE),
	)


func link_at_point(pos: Vector2) -> Dictionary:
	if is_awaiting_resize():
		return {}
	return super.link_at_point(pos)


func track_hover(pos: Vector2) -> void:
	if not visible or not is_active():
		clear_hover()
		return
	_has_pointer = true
	_pointer_pos = pos
	var hovered := dismiss_rect().has_point(pos)
	if hovered != _dismiss_hovered:
		_dismiss_hovered = hovered
		queue_redraw()
	if hovered:
		_update_link_hover({})
		return
	_update_link_hover(link_at_point(pos))


func clear_hover() -> void:
	var had_dismiss := _dismiss_hovered
	_dismiss_hovered = false
	super.clear_hover()
	if had_dismiss:
		queue_redraw()


func open_from_monitor(reduced_motion: bool) -> void:
	clear_hover()
	_release_fold()
	_overlay = View.Crop.new()
	_fit = false
	_unfit = false
	_zoom = 0
	_suspended = false
	_reduced = reduced_motion
	var dest := target_rect()
	if reduced_motion:
		_from_rect = dest
		_anim_duration = REDUCED_SECONDS
	else:
		var mrect := _view.monitor_rect() if _view else Rect2()
		if mrect.has_area():
			_from_rect = mrect
			_last_monitor_rect = mrect
		else:
			_from_rect = _scaled_center(dest, FALLBACK_SCALE)
		_anim_duration = OPEN_SECONDS
	_current_rect = _from_rect
	_anim_time = 0.0
	_panel_alpha = 0.0
	_scrim_alpha = 0.0
	_resize_hold_active = true
	_resize_pending_grant = false
	_resize_hold_elapsed = 0.0
	_state = State.OPENING
	_sync_visibility()
	refresh()


func fold_to_monitor(reduced_motion: bool) -> void:
	if _state == State.CLOSED or _state == State.FOLDING:
		return
	if _fold_snapshot == null:
		_freeze_view()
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
	clear_hover()
	_state = State.FOLDING
	_sync_visibility()
	queue_redraw()


func close() -> void:
	_release_fold()
	super.close()
	_state = State.CLOSED
	_yielded = false
	_dismiss_hovered = false
	_fit = false
	_unfit = false
	_zoom = 0
	cell_width = 0.0
	_anim_time = 0.0
	_anim_duration = 0.0
	_from_rect = Rect2()
	_current_rect = Rect2()
	_scrim_alpha = 0.0
	_panel_alpha = 0.0
	_resize_hold_active = false
	_resize_pending_grant = false
	_resize_hold_elapsed = 0.0


func suspend(active: bool) -> void:
	if active:
		clear_hover()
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
	if active:
		clear_hover()
	_sync_visibility()
	if visible:
		refresh()


func _sync_visibility() -> void:
	visible = _state == State.FOLDING or (is_active() and not _suspended and not _yielded)


func content_area() -> Vector2:
	return _inner_rect(target_rect()).size


func _auto_fit_unrequested_grid(area: Vector2) -> bool:
	if not _view or _view.grid_size == Vector2i.ZERO or area.x <= 0.0 or area.y <= 0.0:
		return false
	var grid := _view.grid_size
	var fit_cw := fit_cell_width(area, grid)
	if fit_cw < MIN_FIT_CELL_WIDTH:
		return false
	var min_rows := mini(grid.y, View.MAX_FOOTER_ROWS + 1)
	var columns := maxf(_view.framing_cols, ceilf(area.x * min_rows * 2 / area.y))
	var std_cw := minf(area.x / columns, area.y / 2)
	return floori(area.y / (std_cw * 2)) < grid.y


func cell_at(point: Vector2) -> Vector2i:
	if not _view or not is_active():
		return Vector2i.ZERO
	var inner := _inner_rect(_current_rect if _current_rect.has_area() else target_rect())
	var target_inner := _inner_rect(target_rect())
	var scale := minf(inner.size.x / target_inner.size.x, inner.size.y / target_inner.size.y) \
		if _state == State.OPENING and target_inner.has_area() else 1.0
	return crop_cell_at(_view, _overlay, cell_width * scale, inner, point)


func cell_hit(point: Vector2) -> Vector2i:
	if not _view or not is_active():
		return Vector2i(-1, -1)
	var inner := _inner_rect(_current_rect if _current_rect.has_area() else target_rect())
	var target_inner := _inner_rect(target_rect())
	var scale := minf(inner.size.x / target_inner.size.x, inner.size.y / target_inner.size.y) \
		if _state == State.OPENING and target_inner.has_area() else 1.0
	return crop_cell_hit(_view, _overlay, cell_width * scale, inner, point)


func handle(event: InputEvent) -> bool:
	if not visible or not is_active():
		return false
	if event is InputEventMouseMotion:
		track_hover((event as InputEventMouseMotion).position)
		return false
	var click := event as InputEventMouseButton
	if click and click.pressed and click.button_index == MOUSE_BUTTON_LEFT and dismiss_rect().has_point(click.position):
		dismiss_requested.emit()
		return true
	return super.handle(event)


func refresh() -> void:
	if _state == State.FOLDING and not _fold_regions.is_empty() and not _view.is_fold_frozen():
		# New content took the frozen texture back.
		close()
		return
	if not is_active() or not _view:
		return
	if _resize_hold_active and (_view.grid_fixed or (_requested_grid != Vector2i.ZERO and _view.grid_size == _requested_grid)):
		_resize_hold_active = false
	if _state == State.OPEN or (_state == State.OPENING and _reduced):
		_current_rect = target_rect()
	_layout_overlay()
	if _has_pointer and visible:
		track_hover(_pointer_pos)
	if visible:
		queue_redraw()


func _process(delta: float) -> void:
	if _state == State.OPENING or _state == State.FOLDING or is_awaiting_resize() \
			or (_resize_pending_grant and _resize_hold_elapsed < RESIZE_HANDSHAKE_HOLD_SECONDS):
		advance(delta)


func advance(delta: float) -> void:
	var dt := maxf(delta, 0.0)
	var awaiting := is_awaiting_resize()
	if awaiting or (_resize_pending_grant and _resize_hold_elapsed < RESIZE_HANDSHAKE_HOLD_SECONDS):
		_resize_hold_elapsed += dt
		if _resize_hold_active and _resize_hold_elapsed >= _resize_hold_limit():
			_resize_hold_active = false
			if awaiting:
				if _has_pointer and visible:
					track_hover(_pointer_pos)
				queue_redraw()
	if _state != State.OPENING and _state != State.FOLDING:
		return
	_anim_time = minf(_anim_time + dt, _anim_duration)
	var t := 1.0 if _anim_duration <= 0.0 else clampf(_anim_time / _anim_duration, 0.0, 1.0)
	if _state == State.OPENING:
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
			if _requested_grid == Vector2i.ZERO and not _resize_pending_grant:
				_resize_hold_active = false
		queue_redraw()
	else:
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


# Draw the view's own GPU texture while folding. Reading it back to the CPU
# stalls the pipeline on every exit.
func _freeze_view() -> void:
	_release_fold()
	if not _view or is_awaiting_resize():
		return
	_fold_paper = _view.paper
	var regions := _crop_regions()
	if regions.is_empty():
		return
	_view.freeze_for_fold()
	if _view.is_fold_frozen():
		_fold_regions = regions


func _release_fold() -> void:
	_fold_snapshot = null
	_fold_regions.clear()
	if _view:
		_view.release_fold()


# The crop's body and footer texture regions, and where they sit in the panel.
func _crop_regions() -> Array[Rect2]:
	var regions: Array[Rect2] = []
	if not _view or _view.grid_size == Vector2i.ZERO or _overlay.window.size == Vector2i.ZERO:
		return regions
	var src := source_rect(_view, _overlay)
	var inner := _inner_rect(target_rect())
	if cell_width > 0.0 and inner.has_area() and _view.cell_size.x > 0:
		var extent := src.size * (cell_width / _view.cell_size.x)
		_fold_content_uv = Rect2(((inner.size - extent) * 0.5) / inner.size, extent / inner.size)
	else:
		_fold_content_uv = Rect2(Vector2.ZERO, Vector2.ONE)
	if _overlay.footer_rows > 0:
		var fh := float(_overlay.footer_rows * _view.cell_size.y)
		var foot_y := src.end.y - fh + (_view.grid_size.y - _overlay.window.end.y) * _view.cell_size.y
		regions.append(Rect2(src.position, Vector2(src.size.x, src.size.y - fh)))
		regions.append(Rect2(Vector2(src.position.x, foot_y), Vector2(src.size.x, fh)))
	else:
		regions.append(src)
	return regions


func capture_snapshot_from_image(image: Image) -> void:
	_fold_snapshot = null
	if not image or image.is_empty():
		return
	var regions := _crop_regions()
	if regions.is_empty():
		return
	_fold_paper = _view.paper
	var bounds := Rect2i(Vector2i.ZERO, image.get_size())
	var parts: Array[Rect2i] = []
	for region in regions:
		var part := Rect2i(region.position.floor(), region.size.ceil()).intersection(bounds)
		if not part.has_area():
			return
		parts.append(part)
	if parts.size() == 1:
		_fold_snapshot = ImageTexture.create_from_image(image.get_region(parts[0]))
		return
	var composed := Image.create_empty(maxi(parts[0].size.x, parts[1].size.x),
		parts[0].size.y + parts[1].size.y, false, image.get_format())
	composed.blit_rect(image, parts[0], Vector2i.ZERO)
	composed.blit_rect(image, parts[1], Vector2i(0, parts[0].size.y))
	_fold_snapshot = ImageTexture.create_from_image(composed)


func _draw() -> void:
	var vp := _viewport_size()
	if _scrim_alpha > 0.001 and vp.x > 0.0 and vp.y > 0.0:
		draw_rect(Rect2(Vector2.ZERO, vp), Color(SCRIM_COLOR.r, SCRIM_COLOR.g, SCRIM_COLOR.b, _scrim_alpha))
	if _panel_alpha <= 0.001 or not _current_rect.has_area():
		return
	var paper := _fold_paper if _state == State.FOLDING else (_view.paper if _view else View.PAPER)
	var border := DARK_BORDER if paper.get_luminance() > 0.5 else BORDER_COLOR
	_frame.bg_color = Color(paper.r, paper.g, paper.b, _panel_alpha)
	_frame.border_color = Color(border.r, border.g, border.b, border.a * _panel_alpha)
	_frame.shadow_color = Color(SHADOW_COLOR.r, SHADOW_COLOR.g, SHADOW_COLOR.b, SHADOW_COLOR.a * _panel_alpha)
	draw_style_box(_frame, _current_rect)
	var inner := _inner_rect(_current_rect)
	var tint := Color(1.0, 1.0, 1.0, _panel_alpha)
	if _state == State.FOLDING:
		var snap_rect := Rect2(inner.position + inner.size * _fold_content_uv.position,
			inner.size * _fold_content_uv.size)
		if _fold_snapshot:
			draw_texture_rect(_fold_snapshot, snap_rect, false, tint)
		elif not _fold_regions.is_empty() and _view:
			var tex := _view.get_texture()
			var total := 0.0
			for region in _fold_regions:
				total += region.size.y
			var dest := Rect2(snap_rect.position, Vector2(snap_rect.size.x, 0.0))
			for region in _fold_regions:
				dest.size.y = snap_rect.size.y * region.size.y / maxf(total, 1.0)
				draw_texture_rect_region(tex, dest, region, tint)
				dest.position.y = dest.end.y
		return
	if not _view:
		return
	if _view.grid_size != Vector2i.ZERO and cell_width > 0.0 and not is_awaiting_resize():
		var target_inner := _inner_rect(target_rect())
		var scale := minf(inner.size.x / target_inner.size.x, inner.size.y / target_inner.size.y) \
			if _state == State.OPENING and target_inner.has_area() else 1.0
		draw_crop(self, _view, _overlay, cell_width * scale, inner, tint)
		if not _hovered_link.is_empty():
			draw_link_underline(self, _view, _overlay, cell_width * scale, inner, _hovered_link, _panel_alpha)
	elif not _view._notice.text.is_empty():
		var tex := _view.get_texture()
		if tex:
			var aspect := float(_view.size.x) / maxf(float(_view.size.y), 1.0)
			var w := minf(inner.size.x, inner.size.y * aspect)
			var h := w / aspect
			draw_texture_rect(tex, Rect2(inner.position + (inner.size - Vector2(w, h)) * 0.5, Vector2(w, h)), false, tint)
	var drect := dismiss_rect()
	if drect.has_area():
		var ink := Color(0.12, 0.14, 0.17) if paper.get_luminance() > 0.5 else Color(0.95, 0.91, 0.84)
		if _dismiss_hovered:
			_dismiss_pill.bg_color = Color(ink.r, ink.g, ink.b, 0.14 * _panel_alpha)
			draw_style_box(_dismiss_pill, drect)
		var stroke := Color(ink.r, ink.g, ink.b, (0.85 if _dismiss_hovered else 0.28) * _panel_alpha)
		var center := drect.get_center()
		var r := 4.5
		draw_line(center + Vector2(-r, -r), center + Vector2(r, r), stroke, 1.5, true)
		draw_line(center + Vector2(r, -r), center + Vector2(-r, r), stroke, 1.5, true)


static func _lerp_rect(a: Rect2, b: Rect2, weight: float) -> Rect2:
	return Rect2(a.position.lerp(b.position, weight), a.size.lerp(b.size, weight))


static func _scaled_center(rect: Rect2, factor: float) -> Rect2:
	var sz := rect.size * factor
	return Rect2(rect.get_center() - sz * 0.5, sz)


func _exit_tree() -> void:
	_release_fold()
	super._exit_tree()
