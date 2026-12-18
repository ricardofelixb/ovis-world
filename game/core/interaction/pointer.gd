extends RefCounted

const Interactable = preload("interactable.gd")
var targets: Array[Interactable] = []
var current: Interactable
var active: Interactable


class MousePointer:
	static func ray(eye: Camera3D, point: Vector2) -> Vector3:
		return eye.project_ray_normal(point)


class GamepadPointer:
	static func ray(eye: Camera3D) -> Vector3:
		return -eye.global_basis.z


func hit(origin: Vector3, ray: Vector3) -> Interactable:
	var closest: Interactable
	var distance := INF
	for target in targets:
		var point: Variant = target.bounds.intersects_ray(origin, ray)
		if point is Vector3:
			var contact: Vector3 = point
			var depth := origin.distance_squared_to(contact)
			if depth < distance:
				closest = target
				distance = depth
	return closest


func cycle(direction: int) -> void:
	var index := targets.find(current)
	if index == -1 and direction < 0:
		index = 0
	select(targets[posmod(index + direction, targets.size())])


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
