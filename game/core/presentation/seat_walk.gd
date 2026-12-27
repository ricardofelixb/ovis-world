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
var _shadow: Decal
var _turning := false


func _init(actor: Node3D, origin: Transform3D, map: RID, lounge: Lounge, species: StringName) -> void:
	_actor = actor
	_origin = origin
	_turning = origin.origin.y < 0.23
	for point in _route(map, lounge, origin.origin, actor.global_position):
		_path.add_point(point)
	_length = _path.get_baked_length()
	if _length > 0.001:
		_gait = Gait.new(species)
		actor.set(&"gait", _gait)
		_duration = _length / _gait.speed + RAMP
		actor.global_transform = origin
		_shadow = _floor_shadow()
		if _turning:
			_gait.hop(1.0, 0.0)


# The sofa aisle lies outside the navigation mesh. A recall halfway along
# it must retrace only the part already walked before rejoining the gallery.
func _route(map: RID, lounge: Lounge, start: Vector3, end: Vector3) -> PackedVector3Array:
	var aisle := lounge.aisle
	if aisle.is_empty():
		return NavigationServer3D.map_get_path(map, start, end, true)
	var to_sofa := end.distance_to(lounge.global_position) < 0.7
	var route := PackedVector3Array()
	if _turning:
		var ground := Vector3(start.x, 0, start.z)
		for i in range(1, aisle.size()):
			var nearest := Geometry3D.get_closest_point_to_segment(ground, aisle[i - 1], aisle[i])
			if ground.distance_to(nearest) > 0.1:
				continue
			route.append(ground)
			if to_sofa:
				route.append_array(aisle.slice(i))
				return route
			for j in range(i - 1, -1, -1):
				route.append(aisle[j])
			start = aisle[0]
			break
	elif start.distance_to(lounge.global_position) < 0.7:
		route = aisle.duplicate()
		route.reverse()
		start = route[-1]
	route.append_array(NavigationServer3D.map_get_path(map, start, aisle[0] if to_sofa else end, true))
	if to_sofa:
		route.append_array(aisle)
	return route


func finish() -> void:
	if is_instance_valid(_shadow):
		_shadow.free()
	if is_instance_valid(_actor):
		_actor.transform = Transform3D.IDENTITY
		_actor.set(&"gait", null)


func advance(delta: float, reduced: bool) -> bool:
	_elapsed += delta
	var time := _elapsed - HOP
	if reduced or not _gait or time >= _duration + HOP or not is_instance_valid(_actor):
		finish()
		return false
	if time < 0 and _turning:
		_turn(_elapsed / HOP)
	elif time < 0:
		_hop(_origin, 0, _elapsed / HOP)
	elif time > _duration:
		_hop(_actor.get_parent_node_3d().global_transform, _length, 1 - (time - _duration) / HOP)
	else:
		var ramp := minf(RAMP, _duration * 0.5)
		var near_end := minf(time, _duration - time)
		var travel := near_end * near_end / (2 * ramp) if near_end < ramp else near_end - ramp * 0.5
		var distance := _length * travel / (_duration - ramp)
		_stride(distance if time < _duration * 0.5 else _length - distance)
	_shade()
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
	point.y -= 0.02 * gather
	var facing := seat.basis.slerp(_heading(distance), smoothstep(0.15, 0.93, t))
	facing *= Basis(Vector3.RIGHT, 0.17 * gather)
	_gait.hop(smoothstep(0.05, 0.63, t), arc, land)
	_actor.global_transform = Transform3D(facing, point) * _gait.body


func _stride(distance: float) -> void:
	_gait.stride(distance, _length)
	_actor.global_transform = Transform3D(_heading(distance), _path.sample_baked(distance)) * _gait.body


# A recall in the aisle starts from the live transform. Take three short
# steps around instead of pretending there's another chair under the pet.
func _turn(t: float) -> void:
	var steps := _gait.step * 3.0
	_gait.stride(t * steps, steps)
	var turn := smoothstep(0, 1, t)
	var facing := _origin.basis.slerp(_heading(0), turn)
	var start := _path.sample_baked(0)
	var pose := Transform3D(facing, start) * _gait.body
	_actor.global_transform = _origin.interpolate_with(pose, smoothstep(0, 0.24, t))


# The desk lights don't cast into the aisles. A soft contact on the floor
# fades away as the pet springs up onto the furniture.
func _floor_shadow() -> Decal:
	var shadow := Decal.new()
	var falloff := GradientTexture2D.new()
	falloff.fill = GradientTexture2D.FILL_RADIAL
	falloff.fill_from = Vector2(0.5, 0.5)
	falloff.fill_to = Vector2(1, 0.5)
	falloff.gradient = Gradient.new()
	falloff.gradient.colors = PackedColorArray([Color(0.08, 0.035, 0.02, 0.7), Color(0, 0, 0, 0)])
	shadow.texture_albedo = falloff
	shadow.cull_mask = 1
	shadow.size = Vector3(0.73, 0.14, 0.62)
	shadow.top_level = true
	shadow.visible = false
	_actor.add_child(shadow)
	return shadow


func _shade() -> void:
	var position := _actor.global_position
	var height := maxf(0, position.y - _gait.height)
	_shadow.visible = height < 0.42
	if _shadow.visible:
		_shadow.global_position = Vector3(position.x, 0, position.z)
		_shadow.modulate.a = 1.0 - smoothstep(0, 0.42, height)
