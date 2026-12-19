extends CanvasLayer

signal chosen(number: int)
signal new_workspace(number: int)
signal cancelled

const Floor = preload("res://core/presentation/desk_binder.gd").Floor
const Board = preload("res://core/presentation/operations_board.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const ROW_IDLE := 64
const ROW_IDLE_PART := 76
const ROW_ONE := 74
const ROW_ONE_PART := 86
const ROW_TWO := 94
const ROW_THREE := 116
const MAX_LIST_HEIGHT := 560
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
var _list_height := 0
var _tilt := 0
var _shade := ColorRect.new()
var _plate := Control.new()
var _frame := UiTheme.box(UiTheme.INK, UiTheme.RIM, 0, 2, 18, Color(0, 0, 0, 0.55), UiTheme.CORNER_RADIUS, Vector2(0, 6))
var _action_idle := UiTheme.box(UiTheme.INPUT, UiTheme.BRASS)
var _action_hover := UiTheme.box(UiTheme.BRASS, UiTheme.BRASS)
var _entry: Tween


func _init() -> void:
	hide()
	layer = 4
	add_child(_shade)
	UiTheme.apply(_shade)
	_shade.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED
	_shade.color = Color(0.01, 0.03, 0.05, 0.5)
	_shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_shade.add_child(_plate)
	_plate.draw.connect(_draw_plate)
	_shade.resized.connect(_layout)


static func active_rooms(entry: Floor) -> PackedStringArray:
	var result := PackedStringArray()
	for room in entry.rooms:
		if not room.is_empty():
			result.append(room)
	return result


func shows_star(number: int) -> bool:
	if not preference or number < 1 or number > _floors.size() or not preference.can_star(number):
		return false
	return number == _selected or number == preference.resolve()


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


func _row_height(number: int) -> int:
	var entry := _floors[number - 1]
	var count := active_rooms(entry).size()
	if count == 0:
		return ROW_IDLE_PART if not entry.part.is_empty() else ROW_IDLE
	if count == 1:
		return ROW_ONE_PART if not entry.part.is_empty() else ROW_ONE
	if count == 2:
		return ROW_TWO
	return ROW_THREE


func _total_height() -> int:
	var total := 0
	for number in range(1, _floors.size() + 1):
		total += _row_height(number)
	return total


func _tallest_row() -> int:
	var tallest := ROW_IDLE
	for number in range(1, _floors.size() + 1):
		tallest = maxi(tallest, _row_height(number))
	return tallest


func _visible_count(first: int) -> int:
	if _floors.is_empty():
		return 0
	var used := 0
	var count := 0
	for number in range(first, _floors.size() + 1):
		var h := _row_height(number)
		if count > 0 and used + h > _list_height:
			break
		used += h
		count += 1
	return maxi(1, count)


func _max_first() -> int:
	if _floors.is_empty():
		return 1
	var used := 0
	var first := _floors.size()
	for number in range(_floors.size(), 0, -1):
		var h := _row_height(number)
		if number < _floors.size() and used + h > _list_height:
			break
		used += h
		first = number
	return first


func _layout() -> void:
	var screen := _shade.size
	if _floors.is_empty() or screen.x <= 0 or screen.y <= 0:
		return
	# Keep at least one complete tallest row and the header even in an embedded view.
	var margin := HEAD + EDGE + (FOOT if _has_footer() else 0)
	var tallest := _tallest_row()
	var fit := minf(screen.x / 384, screen.y / (margin + tallest + 32))
	var zoom := minf(fit, clampf(screen.y / 1080, 1, 2))
	_plate.scale = Vector2.ONE * zoom
	var room := screen / zoom - Vector2(24, 32)
	var avail := maxi(tallest, floori(minf(room.y - margin, MAX_LIST_HEIGHT)))
	var total := _total_height()
	_list_height = mini(total, avail)
	_plate.size = Vector2(minf(room.x, 560), margin + _list_height)
	_plate.position = ((screen - _plate.size * zoom) / 2).round()
	_select(_selected)


func _select(number: int) -> void:
	var next := clampi(number, 1, _floors.size())
	if next != _selected:
		_hover = 0
		_hover_new = false
		_failed = false
	_selected = next
	_first = clampi(_first, 1, _max_first())
	if _selected < _first:
		_first = _selected
	_rows = _visible_count(_first)
	while _selected >= _first + _rows and _first < _max_first():
		_first += 1
		_rows = _visible_count(_first)
	_plate.queue_redraw()


func _unmodified_key(event: InputEvent, code: Key) -> bool:
	if not (event is InputEventKey):
		return false
	var key := event as InputEventKey
	return key.keycode == code and not key.ctrl_pressed and not key.alt_pressed and not key.meta_pressed


# Desktop owns cursor capture and forwards viewport events before world actions.
func handle(event: InputEvent) -> bool:
	if not visible:
		return false
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out") \
		or event.is_action_pressed("floors_menu", false, true):
		close()
		cancelled.emit()
	elif event.is_action_pressed("floors_menu", true, true):
		return true
	elif event.is_action_pressed("activate") or event.is_action_pressed("interact"):
		_choose()
	elif preference and event.is_pressed() and not event.is_echo() and (
		_unmodified_key(event, _shortcut()) or
		(event is InputEventJoypadButton and (event as InputEventJoypadButton).button_index == JOY_BUTTON_Y and _gamepad())):
		_toggle()
	elif _can_new_workspace(_selected) and event.is_pressed() and not event.is_echo() and (
		_unmodified_key(event, _new_workspace_shortcut()) or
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
		_first = clampi(_first + step, 1, _max_first())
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
	var y := HEAD
	for i in index:
		y += _row_height(_first + i)
	return Rect2(EDGE, y, _plate.size.x - EDGE * 2, _row_height(_first + index))


func _draw_plate() -> void:
	var w := _plate.size.x
	_plate.draw_style_box(_frame, Rect2(Vector2.ZERO, _plate.size))
	_plate.draw_line(Vector2(12, 2), Vector2(w - 12, 2), UiTheme.BRASS)
	# Stepped brass inlay over the lift doors.
	for i in range(-2, 3):
		var inset := absi(i) * 6
		_plate.draw_rect(Rect2(51 + i * 6, 23 + inset, 3, 42 - inset), UiTheme.BRASS)
	_text(Vector2(85, 34), "M E R I D I A N", 13, UiTheme.BRASS)
	_text(Vector2(84, 65), "Select a floor", 24, UiTheme.IVORY)
	_text(Vector2(w - 106, 34), "CURRENT", 13, UiTheme.BRASS, 76)
	_text(Vector2(w - 106, 65), "%02d" % _current, 26, UiTheme.BRASS, 76)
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
			_text(Vector2(EDGE, _plate.size.y - 20), fit_name(hint, maxf(avail, 40), px), px, UiTheme.IVORY if _failed else UiTheme.BRASS)
		else:
			_text(Vector2(0, _plate.size.y - 20), hint, 16, UiTheme.IVORY if _failed else UiTheme.BRASS, int(w))
	if _rows < _floors.size():
		var total := float(_total_height())
		var before := 0.0
		for n in range(1, _first):
			before += _row_height(n)
		var visible_h := 0.0
		for i in _rows:
			visible_h += _row_height(_first + i)
		var track := float(_list_height)
		var thumb := clampf(track * visible_h / total, 12.0, track)
		var max_before := maxf(1.0, total - visible_h)
		var y := (track - thumb) * clampf(before / max_before, 0.0, 1.0)
		_plate.draw_rect(Rect2(w - 10, HEAD + y, 3, thumb), UiTheme.RIM)


func _new_workspace_box() -> Rect2:
	var w := _plate.size.x
	var width := clampf(w * 0.44, 156.0, 212.0) if preference else minf(224.0, w - EDGE * 2)
	var x := w - EDGE - width if preference else (w - width) * 0.5
	return Rect2(x, _plate.size.y - FOOT, width, FOOT - 10)


func _draw_new_workspace(box: Rect2) -> void:
	_plate.draw_style_box(_action_hover if _hover_new else _action_idle, box)
	var key := _new_workspace_shortcut()
	var suffix := "" if key == KEY_NONE else "  (%s%s)" % [OS.get_keycode_string(key), "/X" if _gamepad() else ""]
	var label := "+ New workspace" + suffix
	var px := 14 if box.size.x < 195 else 15
	var text := fit_name(label, box.size.x - 16, px)
	_text(Vector2(box.position.x, box.position.y + box.size.y * 0.5 + px * 0.35), text, px,
		UiTheme.INK if _hover_new else UiTheme.IVORY, int(box.size.x))


func _star_box(row: Rect2) -> Rect2:
	return Rect2(row.end.x - 60, row.get_center().y - 26, 52, 52)


func _draw_star(box: Rect2, saved: bool, hover: bool) -> void:
	var center := box.get_center()
	_plate.draw_circle(center, 20, UiTheme.INK, true, -1, true)
	if hover:
		_plate.draw_circle(center, 19, UiTheme.BRASS, false, 1.5, true)
	var points := PackedVector2Array()
	for i in 10:
		points.append(center + Vector2.UP.rotated(i * PI / 5) * (12.0 if i % 2 == 0 else 5.5))
	if saved:
		_plate.draw_colored_polygon(points, UiTheme.BRASS)
	points.append(points[0])
	_plate.draw_polyline(points, UiTheme.BRASS, 1.8, true)


func _draw_floor(row: Rect2, number: int, saved: int) -> void:
	var active := number == _selected
	var pos := row.position
	var h := row.size.y
	var entry := _floors[number - 1]
	var rooms := active_rooms(entry)
	var idle := rooms.is_empty()
	_plate.draw_rect(row.grow_individual(0, -2, 0, -2), Color("294044") if active else Color("17282c"))
	if active:
		_plate.draw_rect(Rect2(pos.x, pos.y + 2, 3, h - 4), UiTheme.BRASS)
	var badge_y := h * 0.5 if entry.part.is_empty() else h * 0.5 - 10.0
	_draw_button(pos + Vector2(46, badge_y), number, active)
	if not entry.part.is_empty():
		_text(pos + Vector2(6, badge_y + 40.0), entry.part, 13, UiTheme.IVORY if active else UiTheme.MUTED, 80)
	_plate.draw_line(pos + Vector2(90, 12), pos + Vector2(90, h - 12), Color("53605b"))
	var width := row.size.x - 122
	var can_star := preference != null and preference.can_star(number)
	if can_star:
		width -= 56
		if active or number == saved:
			_draw_star(_star_box(row), number == saved, number == _hover)
	if idle:
		var title_color := UiTheme.BRASS if active else Color("b69c6d")
		_text(pos + Vector2(106, h * 0.5 + 7.0), fit_name(entry.machine, width, 20), 20, title_color)
		return
	var title_y := 36.0 if rooms.size() == 1 and not entry.part.is_empty() else 31.0
	_text(pos + Vector2(106, title_y), fit_name(entry.machine, width, 21), 21, UiTheme.BRASS)
	for slot in rooms.size():
		var baseline := pos + Vector2(106, title_y + 24.0 + 22.0 * slot)
		_text(baseline, fit_name(rooms[slot], width, 17), 17, UiTheme.IVORY)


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
	_plate.draw_circle(center + Vector2.DOWN * 2, 26, Color("070d10"), true, -1, true)
	_plate.draw_circle(center, 24, UiTheme.BRASS if active else UiTheme.RIM, true, -1, true)
	_plate.draw_circle(center, 22, UiTheme.INK, true, -1, true)
	_plate.draw_circle(center, 19, UiTheme.BRASS if active else Color("243538"), true, -1, true)
	_text(center + Vector2(-19, 7), "%02d" % number, 19 if number < 100 else 14, UiTheme.INK if active else UiTheme.IVORY, 38)


func _text(at: Vector2, text: String, px: int, color: Color, width := -1) -> void:
	var align := HORIZONTAL_ALIGNMENT_CENTER if width > 0 else HORIZONTAL_ALIGNMENT_LEFT
	_plate.draw_string(ThemeDB.fallback_font, at, text, align, width, px, color)
