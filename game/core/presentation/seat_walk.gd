extends RefCounted

## The terminal belongs to the destination immediately. Only the mascot travels.
const Lounge = preload("lounge.gd")
const Gait = preload("res://characters/gait.gd")
const HOP := 0.64
const RAMP := 0.24
var _actor: Node3D
var _path := Curve3D.new()
var _origin: Transform3D
var _elapsed := 0.0
var _length := 0.0
var _gait: Gait
var _duration := 0.0


func _init(actor: Node3D, origin: Transform3D, map: RID, lounge: Lounge, species: StringName) -> void:
	_actor = actor
	_origin = origin
	var start := origin.origin
	var end := actor.global_position
	var reverse := start.distance_to(lounge.global_position) < 0.7
	var via := not lounge.aisle.is_empty() and (reverse or end.distance_to(lounge.global_position) < 0.7)
	var route := PackedVector3Array()
	if via and reverse:
		route = lounge.aisle.duplicate()
		route.reverse()
		start = route[-1]
	elif via:
		end = lounge.aisle[0]
	route.append_array(NavigationServer3D.map_get_path(map, start, end, true))
	if via and not reverse:
		route.append_array(lounge.aisle)
	for point in route:
		_path.add_point(point)
	_length = _path.get_baked_length()
	if _length > 0.001:
		_gait = Gait.new(species)
		actor.set(&"gait", _gait)
		_duration = _length / _gait.speed + RAMP
		actor.global_transform = origin


func finish() -> void:
	if is_instance_valid(_actor):
		_actor.transform = Transform3D.IDENTITY
		_actor.set(&"gait", null)


func advance(delta: float, reduced: bool) -> bool:
	_elapsed += delta
	var time := _elapsed - HOP
	if reduced or not _gait or time >= _duration + HOP or not is_instance_valid(_actor):
		finish()
		return false
	if time < 0:
		_hop(_origin, 0, _elapsed / HOP)
	elif time > _duration:
		_hop(_actor.get_parent_node_3d().global_transform, _length, 1 - (time - _duration) / HOP)
	else:
		var ramp := minf(RAMP, _duration * 0.5)
		var near_end := minf(time, _duration - time)
		var travel := near_end * near_end / (2 * ramp) if near_end < ramp else near_end - ramp * 0.5
		var distance := _length * travel / (_duration - ramp)
		_stride(distance if time < _duration * 0.5 else _length - distance)
	return true


# Look across adjacent segments so corners don't snap the pet's neck.
func _heading(distance: float) -> Basis:
	var forward := _path.sample_baked(minf(_length, distance + 0.27)) - _path.sample_baked(maxf(0, distance - 0.27))
	forward.y = 0
	return Basis.looking_at(-forward) if not forward.is_zero_approx() else _origin.basis


# Read backwards on arrival. Gather, push off, fold the feet in flight,
# then absorb the landing before the first step.
func _hop(seat: Transform3D, distance: float, t: float) -> void:
	var air := clampf((t - 0.18) / 0.68, 0, 1)
	var arc := 4.0 * air * (1.0 - air)
	var ground := _path.sample_baked(distance)
	var point := seat.origin.lerp(ground, smoothstep(0, 1, air))
	var lift := clampf(seat.origin.distance_to(ground) * 0.33, 0.29, 0.59)
	point.y = lerpf(seat.origin.y, ground.y, air) + lift * arc
	var gather := sin(PI * smoothstep(0, 0.23, t))
	var land := sin(PI * smoothstep(0.81, 1, t))
	point.y -= 0.035 * gather + 0.026 * land
	var facing := seat.basis.slerp(_heading(distance), smoothstep(0.15, 0.93, t))
	facing *= Basis(Vector3.RIGHT, 0.17 * gather + 0.09 * land)
	_gait.hop(smoothstep(0.05, 0.63, t), arc)
	_actor.global_transform = Transform3D(facing, point) * _gait.body


func _stride(distance: float) -> void:
	_gait.stride(distance, _length)
	_actor.global_transform = Transform3D(_heading(distance), _path.sample_baked(distance)) * _gait.body
