extends CanvasLayer

signal chosen(number: int)
signal new_workspace(number: int)
signal cancelled

const Floor = preload("res://core/presentation/desk_binder.gd").Floor
const Board = preload("res://core/presentation/operations_board.gd")
const INK := Color("101c20")
const BRASS := Color("ffda92")
const IVORY := Color("fff3dc")
const RIM := Color("b48a57")
const PITCH := 124
const HEAD := 88
const EDGE := 16
const FOOT := 40
const StartingFloor = preload("starting_floor.gd")

var preference: StartingFloor
var _failed := false
var _hover := 0
var _hover_new := false

var _floors: Array[Floor] = []
var _current := 1
var _selected := 1
var _first := 1
var _rows := 0
var _tilt := 0
var _shade := ColorRect.new()
var _plate := Control.new()
var _frame := StyleBoxFlat.new()
var _action_idle := StyleBoxFlat.new()
var _action_hover := StyleBoxFlat.new()
var _entry: Tween


func _init() -> void:
	hide()
	layer = 4
	add_child(_shade)
	_shade.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED
	_shade.color = Color(0.01, 0.03, 0.05, 0.5)
	_shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_shade.add_child(_plate)
	_plate.draw.connect(_draw_plate)
	_shade.resized.connect(_layout)
	_frame.bg_color = INK
	_frame.border_color = RIM
	_frame.set_border_width_all(2)
	_frame.set_corner_radius_all(10)
	_frame.shadow_color = Color(0, 0, 0, 0.55)
	_frame.shadow_size = 18
	_frame.shadow_offset = Vector2(0, 6)
	for box: StyleBoxFlat in [_action_idle, _action_hover]:
		box.border_color = BRASS
		box.set_border_width_all(1)
		box.set_corner_radius_all(6)
	_action_idle.bg_color = Color("20353a")
	_action_hover.bg_color = BRASS


func open(current: int, floors: Array[Floor], reduced: bool) -> void:
	_selected = current
	_first = 1
	_tilt = 0
	_failed = false
	_hover = 0
	_hover_new = false
	update_floors(current, floors)
	show()
	if _entry:
		_entry.kill()
	_shade.modulate = Color.WHITE
	offset.y = 0
	if not reduced and is_inside_tree():
		_entry = create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_entry.tween_property(_shade, "modulate:a", 1.0, 0.12).from(0.0)
		_entry.tween_property(self, "offset:y", 0.0, 0.16).from(10.0)


func update_floors(current: int, floors: Array[Floor]) -> void:
	_current = current
	_floors = floors
	_layout()


func close() -> void:
	hide()


func _layout() -> void:
	var screen := _shade.size
	if _floors.is_empty() or screen.x <= 0 or screen.y <= 0:
		return
	# Keep at least one complete row and the header even in an embedded view.
	var margin := HEAD + EDGE + (FOOT if _has_footer() else 0)
	var fit := minf(screen.x / 384, screen.y / (margin + PITCH + 32))
	var zoom := minf(fit, clampf(screen.y / 1080, 1, 2))
	_plate.scale = Vector2.ONE * zoom
	var room := screen / zoom - Vector2(24, 32)
	_rows = clampi(floori((room.y - margin) / PITCH), 1, mini(6, _floors.size()))
	_plate.size = Vector2(minf(room.x, 560), margin + PITCH * _rows)
	_plate.position = ((screen - _plate.size * zoom) / 2).round()
	_select(_selected)


func _select(number: int) -> void:
	var next := clampi(number, 1, _floors.size())
	if next != _selected:
		_hover = 0
		_hover_new = false
		_failed = false
	_selected = next
	# Reveal the selection, then fill any empty space after a resize or removal.
	_first = clampi(_first, _selected - _rows + 1, _selected)
	_first = clampi(_first, 1, _floors.size() - _rows + 1)
	_plate.queue_redraw()


# Desktop owns cursor capture and forwards viewport events before world actions.
func handle(event: InputEvent) -> bool:
	if not visible:
		return false
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out"):
		close()
		cancelled.emit()
	elif event.is_action_pressed("activate") or event.is_action_pressed("interact"):
		_choose()
	elif preference and event.is_pressed() and not event.is_echo() and (
		(event is InputEventKey and (event as InputEventKey).keycode == _shortcut()) or
		(event is InputEventJoypadButton and (event as InputEventJoypadButton).button_index == JOY_BUTTON_Y and _gamepad())):
		_toggle()
	elif _can_new_workspace(_selected) and event.is_pressed() and not event.is_echo() and (
		(event is InputEventKey and (event as InputEventKey).keycode == _new_workspace_shortcut()) or
		(event is InputEventJoypadButton and (event as InputEventJoypadButton).button_index == JOY_BUTTON_X and _gamepad())):
		_start_new_workspace()
	elif event.is_action("ui_down") or event.is_action("ui_up"):
		_navigate(event)
	elif event is InputEventMouse:
		_mouse(event as InputEventMouse)
	return true


# Remaps take precedence, even if changed while the directory is open.
func _shortcut() -> Key:
	var key := InputEventKey.new()
	for code: Key in [KEY_F, KEY_R, KEY_G]:
		key.keycode = code
		if not key.is_action("interact") and not key.is_action("activate"):
			return code
	return KEY_NONE


func _new_workspace_shortcut() -> Key:
	var key := InputEventKey.new()
	var star := _shortcut() if preference else KEY_NONE
	for code: Key in [KEY_N, KEY_W, KEY_V]:
		if code == star:
			continue
		key.keycode = code
		if not key.is_action("interact") and not key.is_action("activate"):
			return code
	return KEY_NONE


func _any_drive() -> bool:
	for entry in _floors:
		if entry.can_drive:
			return true
	return false


func _has_footer() -> bool:
	return preference != null or _any_drive()


func _can_new_workspace(number: int) -> bool:
	return number >= 1 and number <= _floors.size() and _floors[number - 1].can_drive


func _start_new_workspace() -> void:
	if not _can_new_workspace(_selected):
		return
	close()
	new_workspace.emit(_selected)


func _gamepad() -> bool:
	return not InputMap.action_get_events("back_out").is_empty()


func _toggle() -> void:
	if preference.can_star(_selected):
		_failed = not preference.toggle(_selected)
		_plate.queue_redraw()


func _navigate(event: InputEvent) -> void:
	var step := int(event.is_action_pressed("ui_down", true)) - int(event.is_action_pressed("ui_up", true))
	if event is InputEventJoypadMotion:
		if step == _tilt:
			return
		_tilt = step
	if step:
		_select(_selected + step)


func _choose() -> void:
	close()
	chosen.emit(_selected)


func _mouse(event: InputEventMouse) -> void:
	var button := event as InputEventMouseButton
	if button and not button.pressed:
		return
	if button and button.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		var step := 1 if button.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1
		_first += step
		_select(_selected + step)
		return
	var point := _plate.get_global_transform_with_canvas().affine_inverse() * event.position
	var hover_new := _can_new_workspace(_selected) and _new_workspace_box().has_point(point)
	if hover_new and event.is_action_pressed("point"):
		_start_new_workspace()
		return
	var hover := 0
	if not hover_new:
		for i in _rows:
			var row := _row(i)
			if not row.has_point(point):
				continue
			if _selected != _first + i:
				_select(_first + i)
			if preference and preference.can_star(_selected) and _star_box(row).has_point(point):
				hover = _selected
				if event.is_action_pressed("point"):
					_toggle()
			elif event.is_action_pressed("point"):
				_choose()
			break
	if _hover != hover or _hover_new != hover_new:
		_hover = hover
		_hover_new = hover_new
		_plate.queue_redraw()


func _row(index: int) -> Rect2:
	return Rect2(EDGE, HEAD + PITCH * index, _plate.size.x - EDGE * 2, PITCH)


func _draw_plate() -> void:
	var w := _plate.size.x
	_plate.draw_style_box(_frame, Rect2(Vector2.ZERO, _plate.size))
	_plate.draw_line(Vector2(12, 2), Vector2(w - 12, 2), BRASS)
	# Stepped brass inlay over the lift doors.
	for i in range(-2, 3):
		var inset := absi(i) * 6
		_plate.draw_rect(Rect2(51 + i * 6, 23 + inset, 3, 42 - inset), BRASS)
	_text(Vector2(85, 34), "M E R I D I A N", 13, BRASS)
	_text(Vector2(84, 65), "Select a floor", 24, IVORY)
	_text(Vector2(w - 106, 34), "CURRENT", 13, BRASS, 76)
	_text(Vector2(w - 106, 65), "%02d" % _current, 26, BRASS, 76)
	var saved := preference.resolve() if preference else 0
	for i in _rows:
		_draw_floor(_row(i), _first + i, saved)
	var can_new := _can_new_workspace(_selected)
	if can_new:
		_draw_new_workspace(_new_workspace_box())
	if preference:
		var hint := OS.get_keycode_string(_shortcut()) + ("  /  Y" if _gamepad() else "")
		hint += "    Clear starting floor" if saved == _selected else "    Set starting floor"
		if not preference.can_star(_selected):
			hint = "No machine on this floor"
		elif _failed:
			hint = "Could not save starting floor"
		if can_new:
			var avail := _new_workspace_box().position.x - EDGE - 12
			var px := 14 if avail < 230 else 15
			_text(Vector2(EDGE, _plate.size.y - 16), fit_name(hint, maxf(avail, 40), px), px, IVORY if _failed else BRASS)
		else:
			_text(Vector2(0, _plate.size.y - 20), hint, 16, IVORY if _failed else BRASS, int(w))
	if _rows < _floors.size():
		var track := _rows * PITCH
		var thumb := maxf(12, float(track * _rows) / _floors.size())
		var y := (track - thumb) * (_first - 1) / (_floors.size() - _rows)
		_plate.draw_rect(Rect2(w - 10, HEAD + y, 3, thumb), RIM)


func _new_workspace_box() -> Rect2:
	var w := _plate.size.x
	var width := clampf(w * 0.44, 156.0, 212.0) if preference else minf(224.0, w - EDGE * 2)
	var x := w - EDGE - width if preference else (w - width) * 0.5
	return Rect2(x, _plate.size.y - FOOT + 4, width, FOOT - 10)


func _draw_new_workspace(box: Rect2) -> void:
	_plate.draw_style_box(_action_hover if _hover_new else _action_idle, box)
	var key := _new_workspace_shortcut()
	var suffix := "" if key == KEY_NONE else "  (%s%s)" % [OS.get_keycode_string(key), "/X" if _gamepad() else ""]
	var label := "+ New workspace" + suffix
	var px := 14 if box.size.x < 195 else 15
	var text := fit_name(label, box.size.x - 16, px)
	_text(Vector2(box.position.x, box.position.y + box.size.y * 0.5 + px * 0.35), text, px,
		INK if _hover_new else IVORY, int(box.size.x))


func _star_box(row: Rect2) -> Rect2:
	return Rect2(row.end.x - 68, row.get_center().y - 32, 64, 64)


func _draw_star(box: Rect2, saved: bool, hover: bool) -> void:
	var center := box.get_center()
	_plate.draw_circle(center, 24, INK, true, -1, true)
	if hover:
		_plate.draw_circle(center, 23, BRASS, false, 1.5, true)
	var points := PackedVector2Array()
	for i in 10:
		points.append(center + Vector2.UP.rotated(i * PI / 5) * (15 if i % 2 == 0 else 7))
	if saved:
		_plate.draw_colored_polygon(points, BRASS)
	points.append(points[0])
	_plate.draw_polyline(points, BRASS, 2, true)


func _draw_floor(row: Rect2, number: int, saved: int) -> void:
	var active := number == _selected
	var pos := row.position
	_plate.draw_rect(row.grow_individual(0, -2, 0, -2), Color("294044") if active else Color("17282c"))
	if active:
		_plate.draw_rect(Rect2(pos.x, pos.y + 2, 3, PITCH - 4), BRASS)
	var entry := _floors[number - 1]
	_draw_button(pos + Vector2(50, 62 if entry.part.is_empty() else 49), number, active)
	if entry.part:
		_text(pos + Vector2(5, 103), entry.part, 14, IVORY, 90)
	_plate.draw_line(pos + Vector2(98, 15), pos + Vector2(98, PITCH - 15), Color("53605b"))
	var width := row.size.x - 132
	if preference and preference.can_star(number):
		_draw_star(_star_box(row), number == saved, number == _hover)
		width -= 58
	_text(pos + Vector2(113, 33), fit_name(entry.machine, width, 22), 22, BRASS)
	for slot in entry.rooms.size():
		var room := entry.rooms[slot]
		var baseline := pos + Vector2(113, 58 + 24 * slot)
		_text(baseline, "ABC"[slot], 13, BRASS if active else Color("d1b486"))
		var title := fit_name(room, width - 24, 17) if room else "Vacant"
		_text(baseline + Vector2(24, 0), title, 17, IVORY if room else Color("a2b3b1"))


func arrival(number: int, floor_info: Floor, px: int) -> String:
	var width := get_viewport().get_visible_rect().size.x - 2 * EDGE
	var prefix := "Floor %02d · " % number
	var space := width - ThemeDB.fallback_font.get_string_size(prefix, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	if space < px * 6:
		return "Floor %02d\n%s" % [number, fit_name(floor_info.machine, width, px)]
	return prefix + fit_name(floor_info.machine, space, px)


# Keep distinguishing suffixes, even for wide glyphs and narrow windows.
static func fit_name(text: String, width: float, px: int) -> String:
	var low := 0
	var high := mini(text.length(), 64)
	var result := ""
	var limit := high # Most names fit without elision.
	while high > low:
		var candidate := Board._short(text, limit) if limit >= 6 or limit == text.length() else text.left(limit - 1) + "…"
		if ThemeDB.fallback_font.get_string_size(candidate, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x <= width:
			low = limit
			result = candidate
		else:
			high = limit - 1
		limit = ceili((low + high) * .5)
	return result


func _draw_button(center: Vector2, number: int, active: bool) -> void:
	_plate.draw_circle(center + Vector2.DOWN * 2, 31, Color("070d10"), true, -1, true)
	_plate.draw_circle(center, 29, BRASS if active else RIM, true, -1, true)
	_plate.draw_circle(center, 27, INK, true, -1, true)
	_plate.draw_circle(center, 24, BRASS if active else Color("243538"), true, -1, true)
	_text(center + Vector2(-23, 8), "%02d" % number, 22 if number < 100 else 16, INK if active else IVORY, 46)


func _text(at: Vector2, text: String, px: int, color: Color, width := -1) -> void:
	var align := HORIZONTAL_ALIGNMENT_CENTER if width > 0 else HORIZONTAL_ALIGNMENT_LEFT
	_plate.draw_string(ThemeDB.fallback_font, at, text, align, width, px, color)
