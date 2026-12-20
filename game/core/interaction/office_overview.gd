extends CanvasLayer

# A peek at the whole current floor from above. Desktop routes every input
# event here while open and decides what a cancel or a chosen desk means.
signal cancelled
signal desk_chosen(number: int)

const SessionState = preload("res://core/session.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const Board = preload("res://core/presentation/operations_board.gd")
const Picker = preload("res://core/arrival/floor_picker.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const Priority = Board.Team.Priority
const PITCH := 1.08
const LENS := 32.0
const FLIGHT := 0.42
const SETTLE := 0.22
const DIVE := preload("travel_fade.gd").OUT
const Cutaway = preload("res://worlds/meridian/cutaway.gd")
const MARGIN := 3.0
const DESK_BOX := AABB(Vector3(-1.0, 0, -0.8), Vector3(2.0, 1.35, 1.6))
const STRIP := 248
const EDGE := 16
const HEAD := 64
const ROW := 52
const FOOT := 34

var camera := Camera3D.new()
var origin := 0
var flipped := false
var _binder: Binder
var _eye: Camera3D
var _cutaway: Cutaway
var _flight := 0.0
var _returning := false
var _settle := 0.0
var _direction := 0
var _dive := 0.0
var _destination := Vector3.ZERO
var _marks := Control.new()
var _strip := Control.new()
var _callouts: Array[Callout] = []
var _hover := 0
var _hover_row := 0
var _first := 1
var _rows := 0
var _zoom := 1.0
var _bounds := AABB()
var _frame := UiTheme.box(UiTheme.INK, UiTheme.RIM, 0, 2, 18, Color(0, 0, 0, 0.55), UiTheme.CORNER_RADIUS, Vector2(0, 6))
var _pill := UiTheme.box(UiTheme.GLASS, UiTheme.RIM)
var _pill_hover := UiTheme.box(UiTheme.GLASS, UiTheme.BRASS, 0, 2)
var _pill_urgent := UiTheme.box(UiTheme.BRASS, UiTheme.IVORY, 0, 2)
@onready var _session := get_node("/root/Session") as SessionState


class Callout:
	var number := 0
	var at := Vector2()
	var foot := PackedVector2Array()
	var rect := Rect2()
	var hire := false # Vacant desks are clickable only when hiring is possible.
	var label := "" # Empty for vacant desks.
	var status := ""
	var priority := 0

	func clickable() -> bool:
		return hire or not label.is_empty()


func _init() -> void:
	hide()
	layer = 4
	add_child(camera)
	for control: Control in [_marks, _strip]:
		add_child(control)
		control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_marks.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_marks.draw.connect(_draw_marks)
	_strip.draw.connect(_draw_strip)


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
	_hover = 0
	_hover_row = 0
	binder.range_eye = eye
	# Frame every desk and, where the world has one, the walkable floor.
	_bounds = AABB(_spot(1).global_position, Vector3.ZERO)
	for number in range(2, binder.stations.size() + 1):
		_bounds = _bounds.expand(_spot(number).global_position)
	for region: NavigationRegion3D in binder.get_parent().find_children("*", "NavigationRegion3D", true, false):
		for point in region.navigation_mesh.get_vertices() if region.navigation_mesh else PackedVector3Array():
			_bounds = _bounds.expand(region.global_transform * point)
	_bounds = _bounds.grow(MARGIN)
	if binder.get_parent().scene_file_path == "res://worlds/meridian/meridian.tscn":
		_cutaway = Cutaway.new(binder)
	show()
	_layout()
	camera.make_current()


func close() -> void:
	if not visible:
		return
	if _cutaway:
		_cutaway.restore(camera)
		_cutaway = null
	if is_instance_valid(_binder):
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
	_hover = 0
	_layout()


func return_to_eye() -> void:
	_returning = true
	_dive = 0.0
	if _session.reduced_motion or _flight == 0.0:
		close()


func dive(number: int) -> void:
	_destination = _spot(number).global_position
	_dive = DIVE


func handle(event: InputEvent) -> void:
	if _returning or _dive > 0.0:
		return
	var wheel := event as InputEventMouseButton
	if wheel and wheel.button_index not in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		wheel = null
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out") \
		or event.is_action_pressed("overview_menu", false, true):
		cancelled.emit()
	elif event.is_action_pressed("ui_down", true) or event.is_action_pressed("ui_up", true):
		flip(_binder.current_floor + (1 if event.is_action_pressed("ui_down", true) else -1))
	elif wheel:
		if wheel.pressed:
			flip(_binder.current_floor + (1 if wheel.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1))
	elif event is InputEventMouse and _flight == FLIGHT:
		var point := (event as InputEventMouse).position
		var row := _row_at(point)
		var desk := 0 if row else desk_at(point)
		if event.is_action_pressed("point"):
			if row:
				flip(row)
			elif desk:
				desk_chosen.emit(desk)
		elif desk != _hover or row != _hover_row:
			_hover = desk
			_hover_row = row


# Callouts first, then desk volumes from any distance and through partitions.
func desk_at(point: Vector2) -> int:
	for i in range(_callouts.size() - 1, -1, -1):
		var mark := _callouts[i]
		if mark.clickable() and mark.rect.grow(4).has_point(point):
			return mark.number
	var from := camera.project_ray_origin(point)
	var ray := camera.project_ray_normal(point)
	var best := 0
	var nearest := INF
	for mark in _callouts:
		var hit: Variant = (_spot(mark.number).global_transform * DESK_BOX).intersects_ray(from, ray)
		var gap := INF
		if hit is Vector3:
			var at: Vector3 = hit
			gap = from.distance_to(at)
		if mark.clickable() and gap < nearest:
			nearest = gap
			best = mark.number
	return best


func strip_row(number: int) -> Rect2:
	return Rect2(_strip.position + Vector2(0, HEAD + (number - _first) * ROW) * _zoom, Vector2(STRIP, ROW) * _zoom)


func _row_at(point: Vector2) -> int:
	for number in range(_first, _first + _rows):
		if strip_row(number).has_point(point):
			return number
	return 0


func _spot(number: int) -> Node3D:
	var station := _binder.stations[number - 1]
	return station.desk if station.desk else station.slot


func advance(delta: float) -> void:
	var target := 0.0 if _returning else FLIGHT
	_flight = move_toward(_flight, target, FLIGHT if _session.reduced_motion else delta)
	if _returning and _flight == 0.0:
		close()
		return
	_settle = move_toward(_settle, 0.0, delta)
	_dive = move_toward(_dive, 0.0, delta)
	_layout()


func _place(screen: Vector2) -> void:
	var bounds := _bounds
	var side := minf(screen.x / 2, (STRIP + EDGE * 2) * _zoom)
	var tall := tan(deg_to_rad(LENS) / 2)
	var wide := tall * (screen.x - side) / screen.y
	# The near edge sits closer to the lens, so fit it rather than the center.
	var near := bounds.size.z / 2 * cos(PITCH)
	var reach := maxf(bounds.size.x / 2 / wide, bounds.size.z * sin(PITCH) / 2 / tall) + near
	var center := bounds.get_center() * Vector3(1, 0, 1)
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
	var pose := _eye.global_transform.interpolate_with(Transform3D(basis, above), smoothstep(0, 0.59, t))
	pose.origin = _eye.global_position.lerp(above, lift * lift)
	pose.origin.y = lerpf(_eye.global_position.y, above.y, pow(lift, 1.55))
	camera.global_transform = pose
	camera.fov = lerpf(_eye.fov, LENS, lift)
	if _cutaway:
		_cutaway.reveal(camera, smoothstep(0.01, 0.24, t))
	var alpha := smoothstep(0.72, 1.0, t) * (1.0 - smoothstep(0, 0.28, plunge))
	_marks.modulate.a = alpha * (1.0 - beat * 0.45)
	_strip.modulate.a = alpha


func _layout() -> void:
	var screen := get_viewport().get_visible_rect().size
	_zoom = clampf(screen.y / 1080, 1, 2)
	_place(screen)
	var count := _binder.floors.size()
	_rows = mini(count, maxi(1, floori((screen.y / _zoom - EDGE * 2 - HEAD - FOOT) / ROW)))
	_first = clampi(_binder.current_floor - floori(_rows / 2.0), 1, maxi(1, count - _rows + 1))
	_strip.scale = Vector2.ONE * _zoom
	_strip.position = (Vector2.ONE * EDGE + Vector2.LEFT * (1 - _strip.modulate.a) * 30) * _zoom
	_strip.size = Vector2(STRIP, HEAD + _rows * ROW + FOOT)
	_callouts.clear()
	if _marks.modulate.a <= 0:
		return
	var agents := _session.mirror.agents
	for number in range(1, _binder.stations.size() + 1):
		var spot := _spot(number)
		var top := spot.to_global(Vector3.UP * 1.45)
		if camera.is_position_behind(top):
			continue
		var at := camera.unproject_position(top)
		var foot := PackedVector2Array()
		for corner: Vector3 in [Vector3(-1, .78, -.8), Vector3(1, .78, -.8), Vector3(1, .78, .8), Vector3(-1, .78, .8), Vector3(-1, .78, -.8)]:
			foot.append(camera.unproject_position(spot.to_global(corner)))
		var mark := Callout.new()
		mark.number = number
		mark.at = at
		mark.foot = foot
		var key := _binder.stations[number - 1].key
		if key.is_empty():
			mark.hire = not _binder.vacancy(_binder.current_floor, number).is_empty()
			mark.rect = Rect2(at - Vector2(11, 11) * _zoom, Vector2(22, 22) * _zoom)
		else:
			var lead: Dictionary = agents.get(key, {})
			var team := Board.Team.new(lead, _binder.seating.helpers(key), agents)
			mark.label = Picker.fit_name(Board.agent_label(lead, _binder.stale), 170 * _zoom, roundi(15 * _zoom))
			mark.status = "STALE" if _binder.stale else team.status
			mark.priority = team.priority
			var font := ThemeDB.fallback_font
			var width := maxf(font.get_string_size(mark.label, HORIZONTAL_ALIGNMENT_LEFT, -1, roundi(15 * _zoom)).x,
				font.get_string_size(mark.status, HORIZONTAL_ALIGNMENT_LEFT, -1, roundi(11 * _zoom)).x)
			var size := Vector2(width + 34 * _zoom, 42 * _zoom)
			mark.rect = Rect2(at - Vector2(size.x / 2, size.y + 8 * _zoom), size)
		_callouts.append(mark)
	_marks.queue_redraw()
	_strip.queue_redraw()


func _draw_marks() -> void:
	var pulse := 0.0 if _session.reduced_motion else 0.5 + 0.5 * sin(Time.get_ticks_msec() / 260.0)
	for mark in _callouts:
		var hover := mark.number == _hover
		var rect := mark.rect
		if hover:
			_marks.draw_polyline(mark.foot, UiTheme.BRASS, 2.0 * _zoom, true)
		if mark.label.is_empty():
			var center := rect.get_center()
			var radius := rect.size.x / 2
			_marks.draw_circle(center, radius, Color(UiTheme.INK, 0.8), true, -1, true)
			_marks.draw_circle(center, radius, UiTheme.BRASS if hover else UiTheme.BORDER_MUTED, false, 1.5, true)
			if mark.hire:
				var arm := radius * 0.45
				var ink := UiTheme.BRASS if hover else UiTheme.MUTED
				_marks.draw_line(center - Vector2(arm, 0), center + Vector2(arm, 0), ink, 1.5)
				_marks.draw_line(center - Vector2(0, arm), center + Vector2(0, arm), ink, 1.5)
			continue
		var urgent := mark.priority == Priority.INPUT
		var at := mark.at
		_marks.draw_line(Vector2(at.x, rect.end.y), at, UiTheme.BRASS if urgent else UiTheme.RIM, 1.5 * _zoom)
		if urgent:
			_marks.draw_rect(rect.grow((3 + 4 * pulse) * _zoom), Color(UiTheme.BRASS, 0.6 - 0.4 * pulse), false, 2 * _zoom)
		_marks.draw_style_box(_pill_urgent if urgent else _pill_hover if hover else _pill, rect)
		var cue: Color = {Priority.ACTIVE: Board.MINT, Priority.REST: UiTheme.IVORY, Priority.AWAY: UiTheme.MUTED}.get(mark.priority, UiTheme.INK)
		_marks.draw_circle(rect.position + Vector2(14, 15) * _zoom, 4.5 * _zoom, cue, true, -1, true)
		_text(_marks, rect.position + Vector2(24, 20) * _zoom, mark.label, roundi(15 * _zoom), UiTheme.INK if urgent else UiTheme.IVORY)
		_text(_marks, rect.position + Vector2(24, 35) * _zoom, mark.status, roundi(11 * _zoom), UiTheme.INK if urgent else cue)


func _draw_strip() -> void:
	var w := float(STRIP)
	_strip.draw_style_box(_frame, Rect2(Vector2.ZERO, _strip.size))
	_strip.draw_line(Vector2(12, 2), Vector2(w - 12, 2), UiTheme.BRASS)
	_text(_strip, Vector2(EDGE, 28), "O V E R V I E W", 13, UiTheme.BRASS)
	_text(_strip, Vector2(EDGE, 52), "Floor %02d" % _binder.current_floor, 20, UiTheme.IVORY)
	for number in range(_first, _first + _rows):
		var entry := _binder.floors[number - 1]
		var row := Rect2(0, HEAD + (number - _first) * ROW, w, ROW).grow_individual(-8, -2, -8, -2)
		var active := number == _binder.current_floor
		var shade := Color("294044") if active else UiTheme.CONTROL_HOVER if number == _hover_row else Color("17282c")
		_strip.draw_rect(row, shade)
		if active:
			_strip.draw_rect(Rect2(row.position, Vector2(3, row.size.y)), UiTheme.BRASS)
		var badge := Vector2(row.position.x + 26, row.get_center().y)
		_strip.draw_circle(badge, 16, UiTheme.BRASS if active else UiTheme.RIM, true, -1, true)
		_strip.draw_circle(badge, 14, UiTheme.BRASS if active else UiTheme.INK, true, -1, true)
		_text(_strip, badge + Vector2(-14, 5), "%02d" % number, 14, UiTheme.INK if active else UiTheme.IVORY, 28)
		var name := entry.machine + (" · " + entry.part if entry.part else "")
		var room := row.size.x - 62 - (40 if entry.waiting else 0)
		_text(_strip, badge + Vector2(26, 6), Picker.fit_name(name, room, 16), 16, UiTheme.BRASS if active else UiTheme.IVORY)
		if entry.waiting:
			var count := Rect2(row.end.x - 38, badge.y - 11, 30, 22)
			_strip.draw_style_box(_pill_urgent, count)
			_text(_strip, count.position + Vector2(0, 16), str(entry.waiting), 14, UiTheme.INK, 30)
	_text(_strip, Vector2(EDGE, _strip.size.y - 12), "↑ ↓  floors    ·    Esc  close", 13, UiTheme.MUTED)


func _text(canvas: Control, at: Vector2, text: String, px: int, color: Color, width := -1) -> void:
	var align := HORIZONTAL_ALIGNMENT_CENTER if width > 0 else HORIZONTAL_ALIGNMENT_LEFT
	canvas.draw_string(ThemeDB.fallback_font, at, text, align, width, px, color)
