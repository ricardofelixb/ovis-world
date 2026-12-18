extends CanvasLayer

signal chosen(number: int)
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

var _floors: Array[Floor] = []
var _current := 1
var _selected := 1
var _first := 1
var _rows := 0
var _tilt := 0
var _shade := ColorRect.new()
var _plate := Control.new()
var _frame := StyleBoxFlat.new()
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


func open(current: int, floors: Array[Floor], reduced: bool) -> void:
	_selected = current
	_first = 1
	_tilt = 0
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
	var fit := minf(screen.x / 384, screen.y / (HEAD + PITCH + EDGE + 32))
	var zoom := minf(fit, clampf(screen.y / 1080, 1, 2))
	_plate.scale = Vector2.ONE * zoom
	var room := screen / zoom - Vector2(24, 32)
	_rows = clampi(floori((room.y - HEAD - EDGE) / PITCH), 1, mini(6, _floors.size()))
	_plate.size = Vector2(minf(room.x, 560), HEAD + PITCH * _rows + EDGE)
	_plate.position = ((screen - _plate.size * zoom) / 2).round()
	_select(_selected)


func _select(number: int) -> void:
	_selected = clampi(number, 1, _floors.size())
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
	elif event.is_action("ui_down") or event.is_action("ui_up"):
		_navigate(event)
	elif event is InputEventMouse:
		_mouse(event as InputEventMouse)
	return true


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
	for i in _rows:
		if not _row(i).has_point(point):
			continue
		if _selected != _first + i:
			_select(_first + i)
		if event.is_action_pressed("point"):
			_choose()
		return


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
	for i in _rows:
		_draw_floor(_row(i), _first + i)
	if _rows < _floors.size():
		var track := _rows * PITCH
		var thumb := maxf(12, float(track * _rows) / _floors.size())
		var y := (track - thumb) * (_first - 1) / (_floors.size() - _rows)
		_plate.draw_rect(Rect2(w - 10, HEAD + y, 3, thumb), RIM)


func _draw_floor(row: Rect2, number: int) -> void:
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
