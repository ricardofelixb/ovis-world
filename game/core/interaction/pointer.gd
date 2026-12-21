extends RefCounted

const Interactable = preload("interactable.gd")
var targets: Array[Interactable] = []
var walls: Array[AABB] = []
var current: Interactable
var active: Interactable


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


func hit(origin: Vector3, ray: Vector3) -> Interactable:
	var closest: Interactable
	var wall_limit := _wall_limit(origin, ray)
	var distance := wall_limit
	for target in targets:
		if target.miniature:
			continue
		var depth := _depth(target.bounds, origin, ray)
		if depth < distance and _within_range(target, depth):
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
		if depth >= mini_distance or not _within_range(target, depth):
			continue
		if closest and (closest.desk == null or closest.desk != target.desk) and depth >= distance:
			continue
		mini_best = target
		mini_distance = depth
	return mini_best if mini_best else closest


func cycle(direction: int, eye: Camera3D = null) -> void:
	var choices: Array[Interactable] = []
	for target in targets:
		if target.tabbable:
			choices.append(target)
	if choices.is_empty():
		select(null)
		return
	var index := choices.find(current)
	if index == -1 and direction > 0 and eye:
		var gazed := hit(eye.global_position, GamepadPointer.ray(eye))
		if gazed and gazed.tabbable:
			select(gazed)
			return
	if index == -1 and direction < 0:
		index = 0
	select(choices[posmod(index + direction, choices.size())])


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
