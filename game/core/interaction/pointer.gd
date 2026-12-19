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


func hit(origin: Vector3, ray: Vector3) -> Interactable:
	var closest: Interactable
	var distance := INF
	for wall in walls:
		distance = minf(distance, _depth(wall, origin, ray))
	# First find the unobstructed desk. Its team sits inside that volume,
	# so only compare their depths against one another, never the enclosing box.
	var limit := distance
	for target in targets:
		if target.miniature:
			continue
		var depth := _depth(target.bounds, origin, ray)
		if depth < distance:
			closest = target
			distance = depth
	if closest and closest.desk:
		for target in targets:
			if not target.miniature or target.desk != closest.desk:
				continue
			if origin.distance_to(target.bounds.get_center()) >= preload("res://core/presentation/desk_miniature.gd").DRAW_DISTANCE:
				continue
			var depth := _depth(target.bounds, origin, ray)
			if depth < limit:
				closest = target
				limit = depth
	return closest


func cycle(direction: int) -> void:
	var choices: Array[Interactable] = []
	for target in targets:
		if target.tabbable:
			choices.append(target)
	if choices.is_empty():
		select(null)
		return
	var index := choices.find(current)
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
