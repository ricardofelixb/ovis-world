extends RefCounted

const PACE := {&"sheep": .95, &"penguin": 1.1, &"crab": 1.14, &"arch": .9, &"pi": 1.05, &"herald": .98}
const HOLD := 0.35
## On a couch the hips stay planted: the head glances over one shoulder and the
## upper body follows only a little. The crab is one block, so it turns as one.
const COUCH_HEAD := 1.0
const COUCH_TWIST := 0.26
const CRAB_TURN := 0.45
## Further back than this, a listener keeps whichever shoulder saw them last.
const BEHIND := PI - 0.6

# The stream owns attention across consonants and pauses. The actor owns the
# motion so it can settle after a handoff, interruption or natural finish.
var speaking := false
var engaged := false
var yaw := 0.0
var tilt := 0.0
var lift := 0.0
var glance := false
var focus := Vector3.ZERO
## Engaged on a couch, where `twist` turns the upper body and the root never moves.
var seated := false
var twist := 0.0
var _side := 1.0
var _time := 0.0
var _home := Basis.IDENTITY
var _speed := 0.0
var _pace := 1.0
var _hold := 0.0


func reset(actor: Node3D) -> void:
	# A travelling pet's transform belongs to its walk, never to this turn.
	if engaged and not seated and not actor.get(&"gait"):
		actor.basis = _home
	engaged = false
	seated = false
	yaw = 0.0
	twist = 0.0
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
	if actor.get(&"gait"):
		reset(actor)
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
		# Only the pet on the cushion; a couch's helpers stand beside it.
		var seat := actor.get_parent()
		seated = seat != null and seat.name == &"seat_mascot" and seat.get_parent().has_meta(&"couch")
		_home = actor.basis
		engaged = true
	_time += delta
	var aim := actor.to_local(eye.global_position) if near else Vector3.BACK
	var bearing := 0.0
	if near:
		bearing = atan2(aim.x, aim.z) if seated else wrapf(atan2(aim.x, aim.z) + yaw, -PI, PI)
	if seated:
		if absf(bearing) < BEHIND and not is_zero_approx(bearing):
			_side = signf(bearing)
		_swivel(_side * minf(absf(bearing), CRAB_TURN if species == &"crab" else COUCH_HEAD), delta)
		twist = yaw if species == &"crab" else signf(yaw) * COUCH_TWIST * smoothstep(.3, COUCH_HEAD, absf(yaw))
	else:
		# Leave small movements to the neck.
		_swivel(bearing * smoothstep(.35, 1.0, absf(bearing)), delta)
	_expression(near, near and -eye.global_basis.z.dot(offset.normalized()) > .35, delta)
	if not near and absf(yaw) < .005 and tilt < .01:
		reset(actor)
		return
	if not seated:
		actor.basis = _home * Basis(Vector3.UP, yaw)
	var local_eye := actor.to_local(eye.global_position) if eye else Vector3(0, .5, 2)
	var home_eye := local_eye if seated else Basis(Vector3.UP, yaw) * local_eye
	var keep_eye := near or (in_range and local_eye.z > 0.05 and home_eye.z > 0.05)
	_look(local_eye if keep_eye else Vector3(0, .5, 2), bearing)
	glance = false


func _swivel(goal: float, delta: float) -> void:
	# Release the keyboard before turning.
	var error := angle_difference(yaw, goal if _time > .18 else 0.0)
	_speed = move_toward(_speed, clampf(error * 10.0, -6.0, 6.0) * _pace, delta * 32.0)
	var step := clampf(_speed * delta, minf(0, error), maxf(0, error))
	yaw = wrapf(yaw + step, -PI, PI)


func _expression(near: bool, away: bool, delta: float) -> void:
	var blend := 1.0 - exp(-delta * 9.0)
	var target := .13 if away else .04
	tilt = lerpf(tilt, target * _pace if near else 0.0, blend)
	lift = lerpf(lift, 0.0 if seated else .012 * absf(_speed) / 6.0, blend)


func _look(target: Vector3, bearing: float) -> void:
	# Keep the gaze on one shoulder when the listener crosses directly behind.
	focus = target
	if focus.z < .01:
		var shoulder := _side if seated else 1.0 if angle_difference(yaw, bearing) >= 0 else -1.0
		focus.x = maxf(.4, absf(focus.x)) * shoulder
		focus.z = .01
