extends RefCounted

## The terminal belongs to the destination immediately. Only the mascot travels.
const Lounge = preload("lounge.gd")
const Gait = preload("res://characters/gait.gd")
const HOP := 0.64
const RAMP := 0.24
const CLIMB := 2.0
## A seated pet holds still this long while its laptop shuts.
const CLOSING := Lounge.Laptop.LID + Lounge.Laptop.FADE
var _actor: Node3D
var _path := Curve3D.new()
var _origin: Transform3D
var _elapsed := 0.0
var _length := 0.0
var _gait: Gait
var _shadow: Decal
var _turning := false
var _from: Lounge
var _to: Lounge
var _from_u := 0.0
var _to_u := 0.0
var _wait := 0.0
var _lead := HOP
var _duration := 0.0
var _tail := HOP
# Where the pet is on a couch: 0 on the floor in front, 1 settled.
var _couch: Lounge
var _u := 0.0
var _couches: Array[Lounge] = []


## `previous` is state() of the walk this one replaces, or the couch and u the
## pet is seated on.
func _init(actor: Node3D, origin: Transform3D, map: RID, species: StringName, to: Lounge,
		previous: Dictionary) -> void:
	_actor = actor
	_origin = origin
	_to = to
	_couch = previous.get("couch")
	_u = previous.get("u", 0.0)
	var end := actor.global_position
	var points := PackedVector3Array()
	var walked: Array[Lounge] = []
	var earlier: Array = previous.get("couches", [])
	walked.assign(earlier)
	if _couch and _couch == to:
		_to_u = _u
		_lead = 0.0
	elif _couch:
		_from = _couch
		_from_u = _u
		_wait = CLOSING if _u >= 1.0 else 0.0
		_lead = _wait + CLIMB * _from_u
		points = _leave(map, end)
	else:
		_turning = origin.origin.y < 0.23
		points = _approach(map, origin.origin, end, walked)
	_couches.assign((walked + [_from, _to]).filter(func(couch: Lounge) -> bool: return couch != null))
	for point in points:
		_path.add_point(point)
	_length = _path.get_baked_length()
	if to:
		_tail = CLIMB * (1.0 - _to_u)
	if _length <= 0.001 and not _from and not to:
		return
	_gait = Gait.new(species)
	actor.set(&"gait", _gait)
	if _length > 0.001:
		_duration = _length / _gait.speed + RAMP
	actor.global_transform = origin
	_shadow = _floor_shadow()
	if _turning:
		_gait.hop(1.0, 0.0)


func state() -> Dictionary:
	return {"couch": _couch, "u": _u} if _couch else {"couches": _couches}


func _leave(map: RID, end: Vector3) -> PackedVector3Array:
	var out := _from.route.duplicate()
	out.reverse()
	if not _to:
		out.append_array(NavigationServer3D.map_get_path(map, _from.route[0], end, true))
		return out
	# Neighbouring couches share the first part of their routes.
	var shared := 0
	while shared < mini(_from.route.size(), _to.route.size()) and _from.route[shared] == _to.route[shared]:
		shared += 1
	if shared:
		return out.slice(0, out.size() - shared + 1) + _to.route.slice(shared)
	out.append_array(NavigationServer3D.map_get_path(map, _from.route[0], _to.route[0], true))
	return out + _to.route


# A recall between the gallery and a couch must retrace only the part already
# walked, or finish it, rather than cut through the furniture.
func _approach(map: RID, start: Vector3, end: Vector3, couches: Array[Lounge]) -> PackedVector3Array:
	var head := PackedVector3Array()
	var ground := Vector3(start.x, 0, start.z)
	for couch in couches if _turning else ([] as Array[Lounge]):
		for i in range(1, couch.route.size()):
			var nearest := Geometry3D.get_closest_point_to_segment(ground, couch.route[i - 1], couch.route[i])
			if ground.distance_to(nearest) > 0.1:
				continue
			head.append(ground)
			if couch == _to:
				return head + couch.route.slice(i)
			for j in range(i - 1, -1, -1):
				head.append(couch.route[j])
			start = couch.route[0]
			break
		if head:
			break
	head.append_array(NavigationServer3D.map_get_path(map, start, _to.route[0] if _to else end, true))
	return head + _to.route if _to else head


func finish() -> void:
	if is_instance_valid(_shadow):
		_shadow.free()
	if is_instance_valid(_actor):
		_actor.transform = Transform3D.IDENTITY
		_actor.set(&"gait", null)


func advance(delta: float, reduced: bool) -> bool:
	_elapsed += delta
	var time := _elapsed - _lead
	if reduced or not _gait or time >= _duration + _tail or not is_instance_valid(_actor):
		finish()
		return false
	if time < 0 and _from:
		_climb(_from, _from_u - maxf(0, _elapsed - _wait) / CLIMB, _heading(0))
	elif time < 0 and _turning:
		_turn(_elapsed / HOP)
	elif time < 0:
		_hop(_origin, 0, _elapsed / HOP)
	elif time < _duration:
		_couch = null
		var ramp := minf(RAMP, _duration * 0.5)
		var near_end := minf(time, _duration - time)
		var travel := near_end * near_end / (2 * ramp) if near_end < ramp else near_end - ramp * 0.5
		var distance := _length * travel / (_duration - ramp)
		_stride(distance if time < _duration * 0.5 else _length - distance)
	elif _to:
		_climb(_to, _to_u + (time - _duration) / CLIMB,
			_heading(_length) if _duration > 0 else _to.global_basis)
	else:
		_couch = null
		_hop(_actor.get_parent_node_3d().global_transform, _length, 1 - (time - _duration) / HOP)
	_shade()
	return true


# Look across adjacent segments so corners don't snap the pet's neck.
func _heading(distance: float) -> Basis:
	var forward := _path.sample_baked(minf(_length, distance + 0.27)) - _path.sample_baked(maxf(0, distance - 0.27))
	forward.y = 0
	return Basis.looking_at(-forward) if not forward.is_zero_approx() else _origin.basis


# Turn to the couch, forepaws on the edge, heave up and step on, turn round on
# the cushion and settle back. Read backwards to get down.
func _climb(couch: Lounge, u: float, floor_heading: Basis) -> void:
	_couch = couch
	_u = clampf(u, 0, 1)
	u = _u
	couch.press(smoothstep(0.42, 0.7, u))
	var sofa := couch.global_transform
	var out := sofa.basis.orthonormalized()
	var into := out * Basis(Vector3.UP, PI)
	var height := couch.height
	var front := couch.to_local(couch.route[-1]).z
	var sit := smoothstep(0.82, 0.96, u)
	# The body stays low enough for the paws to hold on until a foot is up.
	var rise := 0.6 * smoothstep(0.19, 0.34, u) + 0.4 * smoothstep(0.38, 0.53, u)
	var depth := front - 0.06 * smoothstep(0.18, 0.32, u) - (front - 0.4) * smoothstep(0.36, 0.52, u) \
		- 0.24 * smoothstep(0.52, 0.66, u)
	var facing := floor_heading.orthonormalized().slerp(into, smoothstep(0, 0.16, u)) if u < 0.66 \
		else into * Basis(Vector3.UP, PI * smoothstep(0.66, 0.82, u))
	var frame := Transform3D(facing, sofa * Vector3(0, height * rise, lerpf(depth, 0, sit)))
	var stand := 1.0 - smoothstep(0.84, 0.98, u)
	var lean := 0.34 * sin(PI * smoothstep(0.2, 0.62, u)) + 0.16 * sin(PI * smoothstep(0.82, 1.0, u))
	var dip := 0.02 * sin(PI * smoothstep(0.1, 0.3, u)) + 0.05 * sin(PI * smoothstep(0.3, 0.6, u)) \
		+ 0.012 * sin(PI * smoothstep(0.86, 1.0, u))
	var pose := Transform3D(Basis(Vector3.RIGHT, lean), Vector3.UP * (_gait.height * stand - dip))
	var feet := PackedVector3Array()
	for side: int in [-1, 1]:
		feet.append(_footing(frame, sofa, side, u, front, height))
	var ledge := frame.affine_inverse() * (sofa * Vector3(0, height, 0.3))
	_gait.climb(pose, stand, feet, ledge, smoothstep(0.14, 0.22, u) * (1.0 - smoothstep(0.48, 0.58, u)))
	_actor.global_transform = frame * pose


# One foot up on to the cushion, then the other, with little steps for turns.
# A leg that runs out before then just rides up under the body.
func _footing(frame: Transform3D, sofa: Transform3D, side: int, u: float, front: float, height: float) -> Vector3:
	var turn := u / 0.16 if u < 0.16 else (u - 0.66) / 0.16
	var shuffle := Vector3(0, 0.045 * maxf(0, sin(TAU * turn) * side), 0) if turn > 0 and turn < 1 else Vector3.ZERO
	if u < 0.16 or u >= 0.82:
		return shuffle
	var lead := side > 0
	var up := smoothstep(0.26, 0.38, u) if lead else smoothstep(0.42, 0.54, u)
	var rest := frame.affine_inverse() * sofa
	var under := Vector3(side * 0.1, 0, 0.035)
	var floored := rest * Vector3(-side * 0.1, 0, front - 0.035) - under
	var cushion := rest * Vector3(-side * 0.1, height, 0.27 if lead else 0.2) - under
	var step := floored.lerp(cushion, up) + Vector3.UP * 0.05 * sin(PI * up)
	return step.lerp(shuffle, smoothstep(0.66, 0.7, u))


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
	_couch = null
	var steps := _gait.step * 3.0
	_gait.stride(t * steps, steps)
	var turn := smoothstep(0, 1, t)
	var facing := _origin.basis.slerp(_heading(0), turn)
	var start := _path.sample_baked(0)
	var pose := Transform3D(facing, start) * _gait.body
	_actor.global_transform = _origin.interpolate_with(pose, smoothstep(0, 0.24, t))


# The desk lights don't cast into the aisles. A soft contact on the floor
# fades away as the pet climbs or springs up onto the furniture.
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
