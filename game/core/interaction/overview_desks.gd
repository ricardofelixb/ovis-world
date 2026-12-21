extends Control

# Two annotation rails leave the model itself free of labels. Each room owns
# two columns, so long names can't push the next card off its desk.
const SessionState = preload("res://core/session.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const Board = preload("res://core/presentation/operations_board.gd")
const Picker = preload("res://core/arrival/floor_picker.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const Priority = Board.Team.Priority
const DESK_BOX := AABB(Vector3(-1.1, 0, -0.85), Vector3(2.2, 1.55, 1.7))
# The closest room centers are about 410 layout pixels apart.
const CARD := Vector2(194, 50)
const SPACE := 10
const TEXT_X := 18
const LABEL_PX := 13
const STATUS_PX := 11
const ROOM := Binder.Seating.ROOM

class Mark:
	var desk: Node3D
	var number: int
	var key: String
	var rect: Rect2
	var pin: Vector2
	var front: bool
	var column: int
	var hire: bool
	var pane_name: String
	var label: String
	var status: String
	var priority := Priority.AWAY

	func clickable() -> bool:
		return hire or not pane_name.is_empty()

var on_strip := false:
	set(value):
		on_strip = value
		queue_redraw()
var hover := 0:
	set(value):
		if hover != value:
			hover = value
			queue_redraw()
var _camera: Camera3D
var _marks: Array[Mark] = []
var _choices: Array[int] = []
var _floor := 0
var _headers: Array[Vector2] = []
var _rooms: PackedStringArray
var _projects: PackedStringArray
var _zoom := 1.0
var _card := UiTheme.box(UiTheme.GLASS, UiTheme.BORDER_MUTED)
var _focus := UiTheme.box(UiTheme.CONTROL_HOVER, UiTheme.BRASS, 0, 2)
var _urgent := UiTheme.box(UiTheme.BRASS, UiTheme.IVORY)
@onready var _session := get_node("/root/Session") as SessionState


func populate(binder: Binder, camera: Camera3D, rooms: PackedStringArray, middle_z: float) -> void:
	var previous := _marks[hover - 1].key if hover else ""
	if _floor != binder.current_floor:
		hover = 0
	_floor = binder.current_floor
	_camera = camera
	_rooms = rooms
	if not rooms.is_empty():
		_projects = binder.floors[binder.current_floor - 1].rooms
	_marks.clear()
	var agents := _session.mirror.agents
	for station in binder.stations:
		var mark := Mark.new()
		mark.desk = station.desk if station.desk else station.slot
		mark.number = _marks.size() + 1
		mark.key = station.key
		mark.front = mark.desk.global_position.z > middle_z
		_marks.append(mark)
		if station.key.is_empty():
			mark.hire = not binder.vacancy(binder.current_floor, mark.number).is_empty()
			continue
		var lead: Dictionary = agents.get(station.key, {})
		var team := Board.Team.new(lead, binder.seating.helpers(station.key), agents)
		mark.pane_name = Board.agent_label(lead, binder.stale)
		mark.priority = Priority.AWAY if binder.stale else team.priority
		mark.status = "STALE" if binder.stale else team.status
		if mark.priority == Priority.INPUT:
			mark.status = "NEEDS YOU"
		elif team.total and not binder.stale:
			if team.working:
				mark.status = "WORKING"
			mark.status += "  +%d" % team.total
		mark.status = Picker.fit_name(mark.status, CARD.x - TEXT_X - 6, STATUS_PX)

	_order_desks()
	if hover not in _choices or _marks[hover - 1].key != previous:
		var seat := binder.seating.location(_session.desk_agent_key)
		hover = seat.y if seat.x == _floor and seat.y in _choices else _preferred()


# Use the settled view's axes even before the camera has flown overhead.
func _order_desks() -> void:
	var ordered: Array[Mark] = _marks.duplicate()
	ordered.sort_custom(func(a: Mark, b: Mark) -> bool:
		if a.front != b.front:
			return not a.front
		return a.desk.global_position.x < b.desk.global_position.x)
	_choices.clear()
	var columns: Array[int] = [0, 0]
	for mark in ordered:
		var rail := int(mark.front)
		mark.column = columns[rail]
		columns[rail] += 1
		if mark.clickable():
			_choices.append(mark.number)


func _preferred() -> int:
	var occupied := 0
	for number in _choices:
		var mark := _marks[number - 1]
		if mark.priority == Priority.INPUT:
			return number
		if not occupied and not mark.hire:
			occupied = number
	if occupied or _choices.is_empty():
		return occupied
	return _choices[0]


func cycle(step: int) -> bool:
	var index := _choices.find(hover)
	if on_strip:
		index = -1 if step > 0 else 0
	for i in _choices.size():
		index = posmod(index + step, _choices.size())
		var number := _choices[index]
		if not _marks[number - 1].key.is_empty():
			hover = number
			return true
	return false


func neighbor(direction: Vector2i) -> int:
	var current := _marks[hover - 1]
	var best := 0
	var nearest := INF
	for number in _choices:
		var other := _marks[number - 1]
		var dx := other.column - current.column
		var dy := int(other.front) - int(current.front)
		if direction.x * dx + direction.y * dy <= 0:
			continue
		# Prefer the current rail to even the closest diagonal.
		var distance := absi(dx) + absi(dy) * _marks.size()
		if distance < nearest:
			best = number
			nearest = distance
	return best


func place(bounds: AABB, zoom: float) -> void:
	var resized := _zoom != zoom
	_zoom = zoom
	_headers.clear()
	var back := _camera.unproject_position(Vector3(0, 0, bounds.position.z)).y - 10 * zoom
	var front := _camera.unproject_position(Vector3(0, 0, bounds.end.z)).y + 10 * zoom
	for i in _marks.size():
		var mark := _marks[i]
		var point := mark.desk.global_position
		var at := _camera.unproject_position(point + Vector3.UP * 0.8)
		var x := at.x
		if not _rooms.is_empty():
			# Meridian numbers each four-desk room in address order, which
			# isn't always left-to-right. Take the side from the actual slot.
			if i % ROOM == 0:
				var center := Vector3.ZERO
				for j in ROOM:
					center += _marks[i + j].desk.global_position / ROOM
				_headers.append(Vector2(_camera.unproject_position(center).x, back - (CARD.y + 28) * zoom))
			var middle := _headers[-1].x
			x = middle + signf(at.x - middle) * (CARD.x + SPACE) * zoom / 2
		var y := front if mark.front else back - CARD.y * zoom
		mark.rect = Rect2(Vector2(x - CARD.x * zoom / 2, y).round(), (CARD * zoom).round())
		mark.pin = at + Vector2.DOWN * (1 if mark.front else -1) * 45 * zoom
		# Match the rounded font size used by draw_string, especially at 720p.
		if not mark.pane_name.is_empty() and (resized or mark.label.is_empty()):
			mark.label = Picker.fit_name(mark.pane_name, mark.rect.size.x - roundi((TEXT_X + 6) * zoom), roundi(LABEL_PX * zoom))
	queue_redraw()


func desk_at(point: Vector2) -> int:
	for mark in _marks:
		if mark.clickable() and mark.rect.has_point(point):
			return mark.number
	var from := _camera.project_ray_origin(point)
	var ray := _camera.project_ray_normal(point)
	var best := 0
	var nearest := INF
	for mark in _marks:
		var hit: Variant = (mark.desk.global_transform * DESK_BOX).intersects_ray(from, ray)
		if mark.clickable() and hit is Vector3:
			var at: Vector3 = hit
			var gap := from.distance_to(at)
			if gap < nearest:
				nearest = gap
				best = mark.number
	return best


func _draw() -> void:
	for i in _headers.size():
		var at := _headers[i]
		var title := _rooms[i].to_upper()
		_center(at - Vector2(0, 26 * _zoom), title, 14, UiTheme.BRASS)
		_center(at, Picker.fit_name(_projects[i], 310, 21) if _projects[i] else "Vacant", 21, UiTheme.IVORY)
		for side: int in [-1, 1]:
			draw_line(at + Vector2(side * 84, -31) * _zoom, at + Vector2(side * 164, -31) * _zoom, UiTheme.RIM)
	var pulse := 0.0 if _session.reduced_motion else 0.5 + 0.5 * sin(Time.get_ticks_msec() / 260.0)
	for mark in _marks:
		_draw_mark(mark, pulse)


func _draw_mark(mark: Mark, pulse: float) -> void:
	var active := not on_strip and mark.number == hover
	var urgent := mark.priority == Priority.INPUT
	var rect := mark.rect
	var start := Vector2(rect.get_center().x, rect.position.y if mark.front else rect.end.y)
	var ink := UiTheme.BRASS if active or urgent else UiTheme.TEXT_SOFT
	var width := 2.5 if active else 1.5
	var path := PackedVector2Array([start, Vector2(mark.pin.x, start.y + (mark.pin.y - start.y) * 0.4), mark.pin])
	draw_polyline(path, Color(UiTheme.INK, 0.7), (width + 2) * _zoom, true)
	draw_polyline(path, ink, width * _zoom, true)
	draw_circle(mark.pin, 5 * _zoom, UiTheme.INK, true, -1, true)
	draw_circle(mark.pin, 3 * _zoom, ink, true, -1, true)
	if active:
		var foot := PackedVector2Array()
		for corner: Vector3 in [Vector3(-1.35, .85, -1.35), Vector3(1.35, .85, -1.35), Vector3(1.35, .85, 1.15), Vector3(-1.35, .85, 1.15)]:
			foot.append(_camera.unproject_position(mark.desk.to_global(corner)))
		draw_colored_polygon(foot, Color(UiTheme.BRASS, 0.16))
		foot.append(foot[0])
		draw_polyline(foot, UiTheme.BRASS, 3 * _zoom, true)
	if urgent:
		draw_rect(rect.grow((3 + 3 * pulse) * _zoom), Color(UiTheme.BRASS, 0.75 - 0.55 * pulse), false, 2 * _zoom)
	draw_style_box(_focus if active else _urgent if urgent else _card, rect)
	if mark.label.is_empty():
		_center(rect.get_center() + Vector2.DOWN * 6 * _zoom, "+  Hire" if mark.hire else "Vacant", 15, ink)
		return
	var cue: Color = {Priority.ACTIVE: Board.MINT, Priority.REST: UiTheme.IVORY,
		Priority.AWAY: UiTheme.MUTED}.get(mark.priority, UiTheme.BRASS if active else UiTheme.INK)
	var dot := rect.position + Vector2(9, 16) * _zoom
	draw_circle(dot, 3.5 * _zoom, cue, true, -1, true)
	_text(rect.position + Vector2(TEXT_X, 21) * _zoom, mark.label, LABEL_PX, UiTheme.INK if urgent and not active else UiTheme.IVORY)
	_text(rect.position + Vector2(TEXT_X, 38) * _zoom, mark.status, STATUS_PX, cue)


func _center(at: Vector2, text: String, px: int, color: Color) -> void:
	var span := roundi(330 * _zoom)
	draw_string(ThemeDB.fallback_font, (at - Vector2.RIGHT * span * .5).round(), text, HORIZONTAL_ALIGNMENT_CENTER, span, roundi(px * _zoom), color)


func _text(at: Vector2, text: String, px: int, color: Color) -> void:
	draw_string(ThemeDB.fallback_font, at.round(), text, HORIZONTAL_ALIGNMENT_LEFT, -1, roundi(px * _zoom), color)
