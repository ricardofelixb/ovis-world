extends RefCounted

const PACE := {&"sheep": .95, &"penguin": 1.1, &"crab": 1.14, &"arch": .9, &"pi": 1.05, &"herald": .98}
const HOLD := 0.35

# The stream owns attention across consonants and pauses. The actor owns the
# motion so it can settle after a handoff, interruption or natural finish.
var speaking := false
var engaged := false
var yaw := 0.0
var tilt := 0.0
var lift := 0.0
var glance := false
var focus := Vector3.ZERO
var _time := 0.0
var _home := Basis.IDENTITY
var _speed := 0.0
var _pace := 1.0
var _hold := 0.0


func reset(actor: Node3D) -> void:
	if engaged:
		actor.basis = _home
	engaged = false
	yaw = 0.0
	_speed = 0.0
	_time = 0.0
	_hold = 0.0
	lift = 0.0
	tilt = 0.0
	glance = false


func release() -> void:
	speaking = false
	_hold = 0.0


func advance(actor: Node3D, species: StringName, delta: float) -> void:
	if not speaking and not engaged:
		return
	var eye := actor.get_viewport().get_camera_3d()
	var offset := eye.global_position - actor.global_position if eye else Vector3.ZERO
	var distance := offset.length()
	var in_range := distance > .1 and distance < (6.0 if engaged else 5.5)
	if not in_range:
		_hold = 0.0
	elif speaking:
		_hold = HOLD
	elif _hold > 0.0:
		_hold = maxf(0.0, _hold - delta)
	var near := in_range and (speaking or _hold > 0.0)
	if not engaged:
		if not near:
			return
		_pace = PACE.get(species, 1.0)
		_home = actor.basis
		engaged = true
	_time += delta
	var aim := actor.to_local(eye.global_position) if near else Vector3.BACK
	var bearing := wrapf(atan2(aim.x, aim.z) + yaw, -PI, PI) if near else 0.0
	_swivel(bearing, delta)
	_expression(near, near and -eye.global_basis.z.dot(offset.normalized()) > .35, delta)
	if not near and absf(yaw) < .005 and tilt < .01:
		reset(actor)
		return
	actor.basis = _home * Basis(Vector3.UP, yaw)
	var local_eye := actor.to_local(eye.global_position) if eye else Vector3(0, .5, 2)
	var home_eye := Basis(Vector3.UP, yaw) * local_eye
	var keep_eye := near or (in_range and local_eye.z > 0.05 and home_eye.z > 0.05)
	_look(local_eye if keep_eye else Vector3(0, .5, 2), bearing)
	glance = false


func _swivel(bearing: float, delta: float) -> void:
	# Leave small movements to the neck. Release the keyboard before turning.
	var goal := bearing * smoothstep(.35, 1.0, absf(bearing)) if _time > .18 else 0.0
	var error := angle_difference(yaw, goal)
	_speed = move_toward(_speed, clampf(error * 10.0, -6.0, 6.0) * _pace, delta * 32.0)
	var step := clampf(_speed * delta, minf(0, error), maxf(0, error))
	yaw = wrapf(yaw + step, -PI, PI)


func _expression(near: bool, away: bool, delta: float) -> void:
	var blend := 1.0 - exp(-delta * 9.0)
	var target := .13 if away else .04
	tilt = lerpf(tilt, target * _pace if near else 0.0, blend)
	lift = lerpf(lift, .012 * absf(_speed) / 6.0, blend)


func _look(target: Vector3, bearing: float) -> void:
	# Keep the gaze on one shoulder when the listener crosses directly behind.
	focus = target
	if focus.z < .01:
		focus.x = maxf(.4, absf(focus.x)) * (1 if angle_difference(yaw, bearing) >= 0 else -1)
		focus.z = .01
