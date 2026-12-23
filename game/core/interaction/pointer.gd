extends RefCounted

const Interactable = preload("interactable.gd")
var targets: Array[Interactable] = []
var walls: Array[AABB] = []
var current: Interactable
var active: Interactable
## The room the player stands in. A new Tab tour starts there.
var room := -1
var _origin: Interactable
var _last: Interactable
var _heading := 1


class MousePointer:
	static func ray(eye: Camera3D, point: Vector2) -> Vector3:
		return eye.project_ray_normal(point)


class GamepadPointer:
	static func ray(eye: Camera3D) -> Vector3:
		return -eye.global_basis.z


func _depth(bounds: AABB, origin: Vector3, ray: Vector3) -> float:
	var point: Variant = bounds.intersects_ray(origin, ray)
	if point == null:
		return INF
	var contact: Vector3 = point
	return origin.distance_squared_to(contact)


func _within_range(target: Interactable, depth: float) -> bool:
	if not is_finite(target.max_distance):
		return true
	return target.max_distance >= 0.0 and depth <= target.max_distance * target.max_distance


func _wall_limit(origin: Vector3, ray: Vector3) -> float:
	var limit := INF
	for wall in walls:
		limit = minf(limit, _depth(wall, origin, ray))
	return limit


func unobstructed(origin: Vector3, ray: Vector3, point: Vector3, target: Interactable) -> bool:
	var depth := origin.distance_squared_to(point)
	return depth < _wall_limit(origin, ray) and (not target or depth < _depth(target.bounds, origin, ray))


func hit(origin: Vector3, ray: Vector3, long_range := false) -> Interactable:
	var closest: Interactable
	var wall_limit := _wall_limit(origin, ray)
	var distance := wall_limit
	for target in targets:
		if target.miniature:
			continue
		var depth := _depth(target.bounds, origin, ray)
		if depth < distance and (long_range or _within_range(target, depth)):
			closest = target
			distance = depth
	# Miniatures sit beside or inside their desk's volume, so they beat their own
	# desk when unobstructed by walls or closer targets, and still respect draw distance.
	var mini_best: Interactable
	var mini_distance := wall_limit
	var draw_distance := preload("res://core/presentation/desk_miniature.gd").DRAW_DISTANCE
	for target in targets:
		if not target.miniature:
			continue
		if origin.distance_to(target.bounds.get_center()) >= draw_distance:
			continue
		var depth := _depth(target.bounds, origin, ray)
		if depth >= mini_distance or (not long_range and not _within_range(target, depth)):
			continue
		if closest and (closest.desk == null or closest.desk != target.desk) and depth >= distance:
			continue
		mini_best = target
		mini_distance = depth
	return mini_best if mini_best else closest


# Tab ignores interaction range, but still stops at walls and nearer desks.
func _tab_hit(origin: Vector3, ray: Vector3) -> Interactable:
	var target := hit(origin, ray, true)
	if target and target.miniature and target.desk:
		for lead in targets:
			if lead.tabbable and lead.desk == target.desk:
				return lead
	return target if target and target.tabbable else null


func _tab_visible(eye: Camera3D, target: Interactable, point: Vector3) -> bool:
	var origin := eye.global_position
	return eye.is_position_in_frustum(point) and _tab_hit(origin, origin.direction_to(point)) == target


func _cycle_start(eye: Camera3D, choices: Array[Interactable]) -> Interactable:
	var origin := eye.global_position
	var direct := _tab_hit(origin, GamepadPointer.ray(eye))
	if choices.has(direct):
		return direct
	var center := eye.get_viewport().get_visible_rect().get_center()
	var best := choices[0]
	var distance := INF
	for target in choices:
		var point := target.bounds.get_center()
		if not _tab_visible(eye, target, point):
			# A screen edge or partition can hide the desk center but not the agent.
			var seat := target.desk.get_node_or_null(^"seat_mascot") as Node3D if target.desk else null
			if not seat:
				continue
			point = seat.to_global(Vector3.UP * 0.5)
			if not _tab_visible(eye, target, point):
				continue
		var offset := center.distance_squared_to(eye.unproject_position(point))
		if offset < distance:
			best = target
			distance = offset
	return best


func cycle(direction: int, eye: Camera3D = null) -> void:
	var choices: Array[Interactable] = []
	for target in targets:
		if target.tabbable:
			choices.append(target)
	if choices.is_empty():
		select(null)
		return
	select(step(direction, choices, current, eye))


## The next choice after `from`, or the first of a new tour without one. A tour
## finishes its room, then the workspace's other rooms, then the rest of the floor.
func step(direction: int, choices: Array[Interactable], from: Interactable, eye: Camera3D = null) -> Interactable:
	var next: Interactable
	if choices.has(from):
		# Turning back where the tour began stays in that room too.
		if from != _last or not choices.has(_origin) or (from == _origin and direction != _heading):
			_origin = from
			_heading = direction
		var order := _tour(choices)
		next = order[posmod(order.find(from) + direction, order.size())]
	else:
		var near := choices.filter(func(target: Interactable) -> bool: return target.room == room)
		if room == -1 or near.is_empty():
			near = choices
		next = near[-1] if direction < 0 else _cycle_start(eye, near) if eye else near[0]
		_origin = next
		_heading = direction
	_last = next
	return next


# Runs forward from the origin, or up to it when the tour runs backward.
func _tour(choices: Array[Interactable]) -> Array[Interactable]:
	var home: Array[Interactable] = []
	var kin: Array[Interactable] = []
	var others: Array[Interactable] = []
	var start := choices.find(_origin)
	for i in choices.size():
		var target := choices[(start + i) % choices.size()]
		if target.room == _origin.room:
			home.append(target)
		elif target.workspace == _origin.workspace:
			kin.append(target)
		else:
			others.append(target)
	if _heading > 0:
		home.append_array(kin)
		home.append_array(others)
		return home
	home.append(home.pop_front())
	home.append_array(others)
	home.append_array(kin)
	return home


func select(target: Interactable) -> void:
	if current == target:
		return
	if current:
		current.unhovered.emit()
	current = target
	if current:
		current.hovered.emit()


func activate() -> void:
	if current:
		current.activated.emit()


func focus(target: Interactable) -> void:
	if active == target:
		return
	if active:
		active.unfocused.emit()
	active = target
	if active:
		active.focused.emit()
