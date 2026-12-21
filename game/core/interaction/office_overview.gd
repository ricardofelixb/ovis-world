extends CanvasLayer

signal cancelled
signal desk_chosen(number: int)

const SessionState = preload("res://core/session.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const Picker = preload("res://core/arrival/floor_picker.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const Cutaway = preload("res://worlds/meridian/cutaway.gd")
const PITCH := 1.08
const LENS := 32.0
const FLIGHT := 0.42
const SETTLE := 0.22
const DIVE := preload("travel_fade.gd").OUT
const MARGIN := 2.5
const STRIP := 248
const EDGE := 16
const HEAD := 88
const ROW := 56
const FOOT := 62

var camera := Camera3D.new()
var origin := 0
var flipped := false
var desks := preload("overview_desks.gd").new()
var _binder: Binder
var _eye: Camera3D
var _cutaway: Cutaway
var _flight := 0.0
var _returning := false
var _settle := 0.0
var _direction := 0
var _dive := 0.0
var _destination := Vector3.ZERO
var _strip := Control.new()
var _hover_row := 0
var _first := 1
var _rows := 0
var _zoom := 1.0
var _bounds := AABB()
var _frame := UiTheme.box(UiTheme.INK, UiTheme.RIM, 0, 2, 18, Color(0, 0, 0, 0.55), UiTheme.CORNER_RADIUS, Vector2(0, 6))
var _urgent := UiTheme.box(UiTheme.BRASS, UiTheme.IVORY)
@onready var _session := get_node("/root/Session") as SessionState


func _init() -> void:
	hide()
	layer = 4
	add_child(camera)
	for control: Control in [desks, _strip]:
		add_child(control)
		control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	desks.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_strip.draw.connect(_draw_strip)
	desks.resized.connect(func() -> void:
		if visible:
			_layout())


func open(binder: Binder, eye: Camera3D) -> void:
	_binder = binder
	_eye = eye
	_flight = FLIGHT if _session.reduced_motion else 0.0
	_returning = false
	_settle = 0.0
	_dive = 0.0
	camera.far = maxf(eye.far, 600)
	camera.near = eye.near
	origin = binder.current_floor
	flipped = false
	desks.hover = 0
	desks.on_strip = false
	_hover_row = 0
	binder.range_eye = eye
	# Frame every desk and, where the world has one, the walkable floor.
	_bounds = AABB(binder.stations[0].slot.global_position, Vector3.ZERO)
	for station in binder.stations:
		_bounds = _bounds.expand(station.slot.global_position)
	for region: NavigationRegion3D in binder.get_parent().find_children("*", "NavigationRegion3D", true, false):
		for point in region.navigation_mesh.get_vertices() if region.navigation_mesh else PackedVector3Array():
			_bounds = _bounds.expand(region.global_transform * point)
	_bounds = _bounds.grow(MARGIN)
	if binder.get_parent().scene_file_path == "res://worlds/meridian/meridian.tscn":
		_cutaway = Cutaway.new(binder)
	binder.changed.connect(_refresh)
	_refresh()
	show()
	camera.make_current()


func _refresh() -> void:
	desks.populate(_binder, camera, Cutaway.ROOMS if _cutaway else [], _bounds.get_center().z)
	if not desks.hover:
		desks.on_strip = true
	_layout()


func close() -> void:
	if not visible:
		return
	if _cutaway:
		_cutaway.restore(camera)
		_cutaway = null
	if is_instance_valid(_binder):
		_binder.changed.disconnect(_refresh)
		_binder.range_eye = null
	if is_instance_valid(_eye) and _eye.is_inside_tree():
		_eye.make_current()
	hide()


func _exit_tree() -> void:
	close()


func flip(number: int) -> void:
	if number < 1 or number > _binder.floors.size() or number == _binder.current_floor:
		return
	_direction = signi(number - _binder.current_floor)
	_settle = 0.0 if _session.reduced_motion else SETTLE
	_binder.travel(number)
	flipped = flipped or _binder.current_floor == number


func return_to_eye() -> void:
	_returning = true
	if _session.reduced_motion or _flight == 0.0:
		close()


func dive(number: int) -> void:
	_destination = _binder.stations[number - 1].slot.global_position
	_dive = DIVE


func handle(event: InputEvent) -> void:
	if _returning or _dive > 0.0:
		return
	var motion := event as InputEventMouseMotion
	if motion:
		if _flight == FLIGHT and not motion.relative.is_zero_approx():
			_point(motion.position, false)
		return
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out") \
		or event.is_action_pressed("overview_menu", false, true):
		cancelled.emit()
		return
	var mouse := event as InputEventMouseButton
	if mouse and mouse.pressed:
		if mouse.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			flip(_binder.current_floor + (1 if mouse.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1))
		elif _flight == FLIGHT and mouse.is_action_pressed("point"):
			_point(mouse.position, true)
		return
	_navigate(event)


func _navigate(event: InputEvent) -> void:
	var key := event as InputEventKey
	var code := key.keycode if key and key.pressed and not (key.ctrl_pressed or key.alt_pressed or key.meta_pressed) else KEY_NONE
	if code in [KEY_PAGEUP, KEY_BRACKETLEFT]:
		flip(_binder.current_floor - 1)
	elif code in [KEY_PAGEDOWN, KEY_BRACKETRIGHT]:
		flip(_binder.current_floor + 1)
	elif code >= KEY_1 and code <= KEY_9:
		flip(code - KEY_1 + 1)
	elif code == KEY_TAB and desks.hover:
		if desks.cycle(-1 if key.shift_pressed else 1):
			_focus_strip(false)
	elif event.is_action_pressed("ui_accept"):
		if desks.on_strip:
			_focus_strip(false)
		elif desks.hover:
			desk_chosen.emit(desks.hover)
	elif event.is_action_pressed("ui_left", true) or code in [KEY_A, KEY_H]:
		_move(Vector2i.LEFT)
	elif event.is_action_pressed("ui_right", true) or code in [KEY_D, KEY_L]:
		_move(Vector2i.RIGHT)
	elif event.is_action_pressed("ui_up", true) or code in [KEY_W, KEY_K]:
		_move(Vector2i.UP)
	elif event.is_action_pressed("ui_down", true) or code in [KEY_S, KEY_J]:
		_move(Vector2i.DOWN)


func _point(point: Vector2, click: bool) -> void:
	var row := _row_at(point)
	if row != _hover_row:
		_hover_row = row
		_strip.queue_redraw()
	if row:
		if click:
			flip(row)
		return
	var number := desk_at(point)
	if number:
		desks.hover = number
		_focus_strip(false)
		if click:
			desk_chosen.emit(number)


func _focus_strip(active: bool) -> void:
	if desks.on_strip != active and desks.hover:
		desks.on_strip = active
		_strip.queue_redraw()


func _move(direction: Vector2i) -> void:
	if desks.on_strip:
		if direction.y:
			flip(_binder.current_floor + direction.y)
		elif direction.x > 0:
			_focus_strip(false)
		return
	var number := desks.neighbor(direction)
	if number:
		desks.hover = number
	elif direction.x < 0:
		_focus_strip(true)


func desk_at(point: Vector2) -> int:
	return desks.desk_at(point)


func strip_row(number: int) -> Rect2:
	return Rect2(_strip.position + Vector2(0, HEAD + (number - _first) * ROW) * _zoom, Vector2(STRIP, ROW) * _zoom)


func _row_at(point: Vector2) -> int:
	for number in range(_first, _first + _rows):
		if strip_row(number).has_point(point):
			return number
	return 0


func advance(delta: float) -> void:
	var target := 0.0 if _returning else FLIGHT
	if _flight == target and _settle == 0.0 and _dive == 0.0:
		if not _session.reduced_motion:
			desks.queue_redraw()
		return
	_flight = move_toward(_flight, target, FLIGHT if _session.reduced_motion else delta)
	if _returning and _flight == 0.0:
		close()
		return
	_settle = move_toward(_settle, 0.0, delta)
	if not _returning:
		_dive = move_toward(_dive, 0.0, delta)
	_layout()


func _place(screen: Vector2) -> void:
	var side := (STRIP + EDGE * 2) * _zoom
	var tall := tan(deg_to_rad(LENS) / 2)
	var wide := tall * (screen.x - side) / screen.y
	# Fit the near edge and reserve vertical space for the annotation rails.
	var near := _bounds.size.z / 2 * cos(PITCH)
	var reach := maxf(_bounds.size.x / 2 / wide, _bounds.size.z * sin(PITCH) / (1.32 * tall)) + near
	var center := _bounds.get_center() * Vector3(1, 0, 1)
	var t := _flight / FLIGHT
	var lift := smoothstep(0, 1, t)
	var beat := sin(PI * _settle / SETTLE)
	var plunge := 1.0 - smoothstep(0, DIVE, _dive) if _dive > 0 else 0.0
	var basis := Basis(Vector3.RIGHT, -PITCH)
	# Rise clear of the furniture before tracking sideways. The same curve
	# runs backwards on cancel, even when interrupted halfway through.
	center.x -= side / screen.y * tall * reach
	center.y += _direction * beat * 0.85
	var above := center + basis.z * reach
	above = above.lerp(_destination + basis.z * 6, plunge)
	var at := _eye.global_position.lerp(above, lift * lift)
	at.y = lerpf(_eye.global_position.y, above.y, pow(lift, 1.55))
	# Look down before clearing the window line, even from a seat facing
	# the skyline. Level the horizon independently of the yaw turn.
	var angles := _eye.global_rotation
	var pitch := lerpf(1.40, PITCH, smoothstep(0.28, 0.70, t))
	angles.x = lerpf(angles.x, -pitch, smoothstep(0.04, 0.36, t))
	angles.y = lerp_angle(angles.y, 0, smoothstep(0.08, 0.76, t))
	camera.global_transform = Transform3D(Basis.from_euler(angles), at)
	camera.fov = lerpf(_eye.fov, LENS, lift)
	if _cutaway:
		_cutaway.reveal(camera, smoothstep(0.02, 0.30, t))
	var alpha := smoothstep(0.78, 1.0, t) * (1.0 - smoothstep(0, 0.28, plunge))
	desks.modulate.a = alpha * (1.0 - beat * 0.45)
	_strip.modulate.a = alpha


func _layout() -> void:
	var screen := get_viewport().get_visible_rect().size
	_zoom = minf(screen.x / 1720, screen.y / 990)
	_place(screen)
	var count := _binder.floors.size()
	_rows = mini(count, maxi(1, floori((screen.y / _zoom - EDGE * 2 - HEAD - FOOT) / ROW)))
	_first = clampi(_binder.current_floor - floori(_rows / 2.0), 1, maxi(1, count - _rows + 1))
	_strip.scale = Vector2.ONE * _zoom
	_strip.size = Vector2(STRIP, HEAD + _rows * ROW + FOOT)
	_strip.position = Vector2((EDGE - (1 - _strip.modulate.a) * 30) * _zoom, (screen.y - _strip.size.y * _zoom) / 2).round()
	if desks.modulate.a > 0:
		desks.place(_bounds, _zoom)
		_strip.queue_redraw()


func _draw_strip() -> void:
	var w := float(STRIP)
	_strip.draw_style_box(_frame, Rect2(Vector2.ZERO, _strip.size))
	_strip.draw_line(Vector2(12, 2), Vector2(w - 12, 2), UiTheme.BRASS)
	for i in range(-2, 3):
		var inset := absi(i) * 6
		_strip.draw_rect(Rect2(39 + i * 6, 23 + inset, 3, 42 - inset), UiTheme.BRASS)
	_text(Vector2(74, 34), "O V E R V I E W", 13, UiTheme.BRASS)
	_text(Vector2(73, 65), "Floor %02d" % _binder.current_floor, 25, UiTheme.IVORY)
	for number in range(_first, _first + _rows):
		var entry := _binder.floors[number - 1]
		var row := Rect2(0, HEAD + (number - _first) * ROW, w, ROW).grow_individual(-8, -2, -8, -2)
		var active := number == _binder.current_floor
		var shade := Color("294044") if active else UiTheme.CONTROL_HOVER if number == _hover_row else Color("17282c")
		_strip.draw_rect(row, shade)
		if active:
			_strip.draw_rect(Rect2(row.position, Vector2(3, row.size.y)), UiTheme.BRASS)
			if desks.on_strip:
				_strip.draw_rect(row, UiTheme.BRASS, false, 2)
		var badge := Vector2(row.position.x + 26, row.get_center().y)
		_strip.draw_circle(badge, 16, UiTheme.BRASS if active else UiTheme.RIM, true, -1, true)
		_strip.draw_circle(badge, 14, UiTheme.BRASS if active else UiTheme.INK, true, -1, true)
		_text(badge + Vector2(-14, 5), "%02d" % number, 14, UiTheme.INK if active else UiTheme.IVORY, 28)
		var name := entry.machine + (" · " + entry.part if entry.part else "")
		var room := row.size.x - 62 - (40 if entry.waiting else 0)
		_text(badge + Vector2(26, 6), Picker.fit_name(name, room, 16), 16, UiTheme.BRASS if active else UiTheme.IVORY)
		if entry.waiting:
			var count := Rect2(row.end.x - 38, badge.y - 11, 30, 22)
			_strip.draw_style_box(_urgent, count)
			_text(count.position + Vector2(0, 16), str(entry.waiting), 14, UiTheme.INK, 30)
	var hint := "↑ ↓  floors    ·    →  desks" if desks.on_strip else "Arrows / Tab  desks    ·    Enter  go"
	_text(Vector2(0, _strip.size.y - 36), hint, 13, UiTheme.BRASS, STRIP)
	_text(Vector2(0, _strip.size.y - 15), "PgUp / PgDn  floors    ·    Esc  close", 13, UiTheme.TEXT_SOFT, STRIP)


func _text(at: Vector2, text: String, px: int, color: Color, width := -1) -> void:
	var align := HORIZONTAL_ALIGNMENT_CENTER if width > 0 else HORIZONTAL_ALIGNMENT_LEFT
	_strip.draw_string(ThemeDB.fallback_font, at, text, align, width, px, color)
