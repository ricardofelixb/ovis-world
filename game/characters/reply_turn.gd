extends RefCounted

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


func reset(actor: Node3D) -> void:
	if engaged:
		actor.basis = _home
	engaged = false
	yaw = 0.0
	_speed = 0.0
	_time = 0.0
	lift = 0.0
	tilt = 0.0
	glance = false


func advance(actor: Node3D, species: StringName, delta: float) -> void:
	if not speaking and not engaged:
		return
	var eye := actor.get_viewport().get_camera_3d()
	var offset := eye.global_position - actor.global_position if eye else Vector3.ZERO
	var distance := offset.length()
	var near := speaking and distance > .1 and distance < (6.0 if engaged else 5.5)
	if not engaged:
		if not near:
			return
		_home = actor.basis
		engaged = true
	_time += delta
	var pace := 1.0 + (species.hash() % 9 - 4) * .035
	var aim := actor.to_local(eye.global_position) if near else Vector3.BACK
	var bearing := wrapf(atan2(aim.x, aim.z) + yaw, -PI, PI) if near else 0.0
	# Leave small movements to the neck. Release the keyboard before turning.
	var goal := bearing * smoothstep(.35, 1.0, absf(bearing)) if near and _time > .18 else 0.0
	var error := angle_difference(yaw, goal)
	_speed = move_toward(_speed, clampf(error * 10.0, -6.0, 6.0) * pace, delta * 32.0)
	var step := clampf(_speed * delta, minf(0, error), maxf(0, error))
	yaw = wrapf(yaw + step, -PI, PI)
	if not near and absf(yaw) < .005:
		reset(actor)
		return
	actor.basis = _home * Basis(Vector3.UP, yaw)
	var away := near and -eye.global_basis.z.dot(offset.normalized()) > .35
	var blend := 1.0 - exp(-delta * 7.0)
	tilt = lerpf(tilt, (.13 if away else .04) * pace if near else 0.0, blend)
	lift = lerpf(lift, .012 * absf(_speed) / 6.0, blend)
	glance = near and absf(bearing) < .55 and fmod(_time * pace, 4.7) > 4.36
	# Keep the gaze on one shoulder when the listener crosses directly behind.
	focus = actor.to_local(eye.global_position) if near else Vector3(0, .5, 2)
	if focus.z < .01:
		focus.x = maxf(.4, absf(focus.x)) * (1 if angle_difference(yaw, bearing) >= 0 else -1)
		focus.z = .01
