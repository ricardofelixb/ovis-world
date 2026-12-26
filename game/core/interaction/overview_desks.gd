extends Control

const SessionState = preload("res://core/session.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const Board = preload("res://core/presentation/operations_board.gd")
const Picker = preload("res://core/arrival/floor_picker.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const Priority = Board.Team.Priority
const DESK_BOX := AABB(Vector3(-1.1, 0, -0.85), Vector3(2.2, 1.55, 1.7))
const LABEL_WIDTH := 202
const LABEL_PX := 13
const STATUS_PX := 11
const TEXT_X := 21
const ROOM := Binder.Seating.ROOM

class Mark:
	var desk: Node3D
	var number: int
	var key: String
	var rect: Rect2
	var anchor: Vector2
	var width: float
	var expanded_width: float
	var middle: float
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
		_update_labels()
var hover := 0:
	set(value):
		if hover != value:
			hover = value
			_update_labels()
var _camera: Camera3D
var _marks: Array[Mark] = []
var _choices: Array[int] = []
var _floor := 0
var _headers: Array[Vector2] = []
var _rooms: PackedStringArray
var _projects: PackedStringArray
var _zoom := 1.0
var _hint_at: Vector2
var _tag := UiTheme.box(UiTheme.GLASS, Color.TRANSPARENT, 0, 0, 0, Color.TRANSPARENT, 5)
var _focus := UiTheme.box(UiTheme.INK, UiTheme.IVORY, 0, 1, 6, UiTheme.SHADOW, 5)
var _urgent := UiTheme.box(UiTheme.BRASS, Color.TRANSPARENT, 0, 0, 0, Color.TRANSPARENT, 5)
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
	var agents := _session.visible_agents()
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
		if mark.number > Binder.Seating.DESKS:
			mark.pane_name = "Lounge  ·  " + mark.pane_name
			mark.status = "ON BREAK   ·   " + mark.status
		mark.status = Picker.fit_name(mark.status, LABEL_WIDTH - TEXT_X - 9, STATUS_PX)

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
	var top := _camera.unproject_position(Vector3(0, 0, bounds.position.z)).y
	_hint_at = _camera.unproject_position(Vector3(bounds.get_center().x, 0, bounds.end.z)) + Vector2.DOWN * 42 * zoom
	var px := roundi(LABEL_PX * zoom)
	for i in _marks.size():
		var mark := _marks[i]
		var point := mark.desk.global_position
		mark.anchor = _camera.unproject_position(point + Vector3.UP * 0.8)
		if not _rooms.is_empty():
			var room_index := i / ROOM
			if i % ROOM == 0 and room_index < _rooms.size():
				var count := mini(ROOM, _marks.size() - i)
				if count > 0:
					var center := Vector3.ZERO
					for j in count:
						center += _marks[i + j].desk.global_position / float(count)
					_headers.append(Vector2(_camera.unproject_position(center).x, top - 26 * zoom))
			mark.middle = _headers[room_index].x if room_index < _headers.size() else mark.anchor.x
		if not mark.pane_name.is_empty() and (resized or mark.label.is_empty()):
			var limit := (LABEL_WIDTH - TEXT_X - 9) * zoom
			mark.label = Picker.fit_name(mark.pane_name, limit, px)
			mark.width = _text_width(mark.label, px)
			mark.expanded_width = maxf(mark.width, _text_width(mark.status, roundi(STATUS_PX * zoom)))
	_update_labels()


func _text_width(text: String, px: int) -> float:
	return ThemeDB.fallback_font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x


func _update_labels() -> void:
	for mark in _marks:
		var active := not on_strip and mark.number == hover
		if mark.pane_name.is_empty():
			mark.rect = Rect2()
			if active and mark.hire:
				mark.rect = Rect2((mark.anchor - Vector2.ONE * 14 * _zoom).round(), (Vector2.ONE * 28 * _zoom).round())
			continue
		var width := mark.expanded_width if active else mark.width
		var span := Vector2(width + (TEXT_X + 9) * _zoom, (44 if active else 26) * _zoom).ceil()
		var left := mark.anchor.x - span.x / 2
		# Short names sit over the desk. Only long ones move out from the room's center.
		if not _rooms.is_empty():
			if mark.anchor.x < mark.middle:
				left = minf(left, mark.middle - 4 * _zoom - span.x)
			else:
				left = maxf(left, mark.middle + 4 * _zoom)
		var top := mark.anchor.y - 38 * _zoom - span.y
		if mark.number > Binder.Seating.DESKS:
			left = minf(left, size.x - span.x - 12 * _zoom)
			top = mark.anchor.y + 14 * _zoom
			for other in _marks:
				if other == mark:
					break
				if other.rect.intersects(Rect2(left, top, span.x, span.y)):
					top = other.rect.end.y + 4 * _zoom
		mark.rect = Rect2(Vector2(left, top).round(), span)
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
	if not _rooms.is_empty():
		_draw_hint()
	for i in _headers.size():
		if i >= _rooms.size():
			break
		var project := _projects[i] if i < _projects.size() else ""
		var at := _headers[i]
		_center(at - Vector2(0, 24 * _zoom), _rooms[i].to_upper(), 12, UiTheme.MUTED)
		if project:
			_center(at, Picker.fit_name(project, 310, 21), 21, UiTheme.IVORY)
	for mark in _marks:
		if not mark.rect.has_area():
			continue
		var active := not on_strip and mark.number == hover
		if active:
			_draw_selection(mark.desk)
		if mark.hire:
			_draw_plus(mark.rect)
		else:
			_draw_label(mark, active)


func _draw_plus(rect: Rect2) -> void:
	var center := rect.get_center()
	draw_circle(center, rect.size.x / 2, UiTheme.IVORY, true, -1, true)
	for axis: Vector2 in [Vector2.RIGHT, Vector2.DOWN]:
		draw_line(center - axis * 6 * _zoom, center + axis * 6 * _zoom, UiTheme.INK, 2 * _zoom, true)


func _draw_hint() -> void:
	var hint := "↑ ↓  Floors     ·     →  Desks     ·     Esc  Close"
	if not on_strip and hover:
		var action := "Hire" if _marks[hover - 1].hire else "Visit"
		if hover > Binder.Seating.DESKS:
			action = "Call back"
		hint = "Tab  Agents     ·     Arrows  Desks     ·     Enter  %s     ·     PgUp / PgDn  Floors     ·     Esc  Close" % action
	_center(_hint_at, hint, 14, UiTheme.MUTED, 720)


func _draw_selection(desk: Node3D) -> void:
	var foot := PackedVector2Array()
	for corner: Vector3 in [Vector3(-1.35, .85, -1.35), Vector3(1.35, .85, -1.35), Vector3(1.35, .85, 1.15), Vector3(-1.35, .85, 1.15)]:
		foot.append(_camera.unproject_position(desk.to_global(corner)))
	draw_colored_polygon(foot, Color(UiTheme.IVORY, 0.12))
	foot.append(foot[0])
	draw_polyline(foot, UiTheme.IVORY, 2 * _zoom, true)


func _draw_label(mark: Mark, active: bool) -> void:
	var urgent := mark.priority == Priority.INPUT
	var ink := UiTheme.INK if urgent else UiTheme.IVORY
	var cue: Color = {Priority.ACTIVE: Board.MINT, Priority.REST: UiTheme.IVORY,
		Priority.AWAY: UiTheme.MUTED}.get(mark.priority, UiTheme.INK)
	draw_style_box(_urgent if urgent else _focus if active else _tag, mark.rect)
	var at := mark.rect.position
	draw_circle(at + Vector2(11, 13) * _zoom, 3.5 * _zoom, cue, true, -1, true)
	_text(at + Vector2(TEXT_X, 18) * _zoom, mark.label, LABEL_PX, ink)
	if active:
		_text(at + Vector2(TEXT_X, 35) * _zoom, mark.status, STATUS_PX, cue)


func _center(at: Vector2, text: String, px: int, color: Color, width := 330) -> void:
	var span := roundi(width * _zoom)
	draw_string(ThemeDB.fallback_font, (at - Vector2.RIGHT * span * .5).round(), text, HORIZONTAL_ALIGNMENT_CENTER, span, roundi(px * _zoom), color)


func _text(at: Vector2, text: String, px: int, color: Color) -> void:
	draw_string(ThemeDB.fallback_font, at.round(), text, HORIZONTAL_ALIGNMENT_LEFT, -1, roundi(px * _zoom), color)
