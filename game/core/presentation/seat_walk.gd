extends RefCounted

## The terminal belongs to the destination immediately. Only the mascot travels.
const Lounge = preload("lounge.gd")
const SPEED := 2.4
const STEP := 0.32
const HOP := 0.34
const HIP := 0.14
var _actor: Node3D
var _route := PackedVector3Array()
var _origin: Transform3D
var _distance := 0.0
var _elapsed := 0.0
var _length := 0.0
var _leg := 1


func _init(actor: Node3D, origin: Transform3D, map: RID, lounge: Lounge) -> void:
	_actor = actor
	_origin = origin
	var start := origin.origin
	var end := actor.global_position
	var reverse := start.distance_to(lounge.global_position) < 0.7
	var via := not lounge.aisle.is_empty() and (reverse or end.distance_to(lounge.global_position) < 0.7)
	if via and reverse:
		_route = lounge.aisle.duplicate()
		_route.reverse()
		start = _route[-1]
	elif via:
		end = lounge.aisle[0]
	_route.append_array(NavigationServer3D.map_get_path(map, start, end, true))
	if via and not reverse:
		_route.append_array(lounge.aisle)
	for i in range(1, _route.size()):
		_length += _route[i - 1].distance_to(_route[i])
	if _length > 0:
		actor.global_transform = origin


func finish() -> void:
	if is_instance_valid(_actor):
		_actor.transform = Transform3D.IDENTITY


func advance(delta: float, reduced: bool) -> bool:
	_elapsed += delta
	var progress := (_elapsed - HOP) * SPEED
	if reduced or _length <= 0 or progress >= _length + HOP * SPEED or not is_instance_valid(_actor):
		finish()
		return false
	if progress < 0:
		_hop(_origin, _route[0], _elapsed / HOP)
	elif progress > _length:
		_hop(_actor.get_parent_node_3d().global_transform, _route[-1], 1 - (progress - _length) / (SPEED * HOP))
	else:
		_stride(progress)
	return true


func _hop(seat: Transform3D, ground: Vector3, t: float) -> void:
	var point := seat.origin.lerp(ground + Vector3.UP * HIP, smoothstep(0, 1, t))
	point.y += 0.19 * sin(PI * t)
	_actor.global_transform = Transform3D(seat.basis.rotated(seat.basis.x, 0.16 * sin(PI * t)), point)


func _stride(progress: float) -> void:
	while _leg < _route.size():
		var a := _route[_leg - 1]
		var b := _route[_leg]
		var length := a.distance_to(b)
		if _distance + length < progress or length < 0.001:
			_distance += length
			_leg += 1
			continue
		var phase := PI * progress / STEP
		var heading := Basis.looking_at(a - b)
		var point := a.move_toward(b, progress - _distance)
		point += heading * Vector3(0.035 * sin(phase), HIP + 0.042 * absf(sin(phase)), 0)
		var tilt := Basis.from_euler(Vector3(0.09, 0.08 * cos(phase), -0.14 * sin(phase)))
		_actor.global_transform = Transform3D(heading * tilt, point)
		return
