extends NavigationRegion3D

signal footstep(surface: String)
signal arrived
signal duck_changed(db: float)

const Floor = preload("res://worlds/meridian/floor.gd")
const SessionState = preload("res://core/session.gd")
const SPEED := 1.65
const SPRINT_SPEED := 3.3
const WALK_INTENSITY := 0.55
const MIN_STEP_INTENSITY := 0.15
const EASE := 0.25
const SPRINT_FOV_IN_SECONDS := 0.55
const SPRINT_FOV_OUT_SECONDS := 0.45
const MAX_STEP := 0.125 # Half a floor cell so the nearest edge stays on this side.
const STAND := Vector3.UP * 1.65
const SIT_SECONDS := 0.6
const LOOK_SPEED := 1.75
const LOOK_ACCEL := 14.0
const LOOK_DECEL := 18.0
const PITCH_LOOK_SPEED := 1.1
const PITCH_LOOK_ACCEL := 8.0
const PITCH_LOOK_DECEL := 11.0
const PITCH_LIMIT := 1.4

var body: Node3D
var eye: Camera3D
var fov := 80.0
var seated := false
var duck_db := 0.0
var step_intensity := WALK_INTENSITY
var standing: bool:
	get: return not seated and _time >= SIT_SECONDS
var moving: bool:
	get: return not _route.is_empty()
var sprint_blend: float:
	get: return smoothstep(0.0, 1.0, _sprint_progress)
var sprint_fov_blend: float:
	get:
		var t := _sprint_fov_progress
		return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)
var velocity: Vector3:
	get: return _velocity * lerpf(1.0, SPRINT_SPEED / SPEED, sprint_blend)
var _route := PackedVector3Array()
var _velocity := Vector3.ZERO
var _sprint_progress := 0.0
var _sprint_fov_progress := 0.0
var _look_velocity := Vector2.ZERO
var _stride := 0.0
var _standing_angles := Vector3.ZERO
var _from: Transform3D
var _to: Transform3D
var _from_fov: float
var _to_fov: float
var _time := SIT_SECONDS
@onready var session := get_node("/root/Session") as SessionState


func setup(user: Node3D, camera: Camera3D) -> void:
	navigation_mesh = Floor.new()
	body = user
	eye = camera
	eye.transform = Transform3D(Basis.IDENTITY, STAND)
	eye.far = 5000
	eye.fov = fov


func go(point: Vector3) -> bool:
	stop()
	var map := get_navigation_map()
	if NavigationServer3D.map_get_iteration_id(map) == 0:
		return false
	var start := body.global_position
	# Follow the brass line out of the lift before turning for the desk.
	if absf(start.x) <= 1 and start.z > 3 and point.x > 3 and point.z < -1:
		start = Vector3(0, 0, 0.5)
		_route.append(start)
	_route.append_array(NavigationServer3D.map_get_path(map, start, point, true))
	if _route.is_empty() or _route[-1].distance_to(point) > 0.04:
		stop()
		return false
	return true


# Stop at the reachable endpoint without activating the target.
func approach(point: Vector3, facing: Vector3) -> bool:
	if not go(point):
		return false
	body.global_position = _route[-1]
	stop()
	# Discard any return animation from the previous seat.
	_time = SIT_SECONDS
	eye.position = STAND
	eye.look_at(facing)
	eye.fov = fov
	return true


func visit(point: Vector3, facing: Vector3) -> bool:
	if not approach(point, facing):
		return false
	arrived.emit()
	if seated:
		_frame(SIT_SECONDS)
	return true


func stop() -> void:
	_route.clear()
	_velocity = Vector3.ZERO
	if standing and (_sprint_progress > 0.0 or _sprint_fov_progress > 0.0):
		eye.fov = fov
	_sprint_progress = 0.0
	_sprint_fov_progress = 0.0
	stop_look()


func stop_look() -> void:
	_look_velocity = Vector2.ZERO


# Stand level at a place, facing its forward. Drops any walk or seat return
# still in flight so neither can carry on from the old pose afterwards.
func arrive(place: Transform3D) -> void:
	leave()
	stop()
	_time = SIT_SECONDS
	body.global_transform = place
	eye.transform = Transform3D(Basis.IDENTITY, STAND)
	eye.fov = fov


func look(delta: Vector2) -> void:
	stop_look()
	if not seated and _time >= SIT_SECONDS:
		_apply_look(delta)


func step_look(delta: float, stick: Vector2, instant := false) -> void:
	if seated or _time < SIT_SECONDS or delta <= 0.0:
		stop_look()
		return
	var target := Vector2(stick.x * LOOK_SPEED, stick.y * PITCH_LOOK_SPEED)
	if instant:
		_look_velocity = target
	else:
		var yaw_rate := LOOK_ACCEL if stick != Vector2.ZERO else LOOK_DECEL
		var pitch_rate := PITCH_LOOK_ACCEL if stick.y != 0.0 else PITCH_LOOK_DECEL
		_look_velocity.x = lerpf(_look_velocity.x, target.x, 1.0 - exp(-yaw_rate * delta))
		_look_velocity.y = lerpf(_look_velocity.y, target.y, 1.0 - exp(-pitch_rate * delta))
		if stick == Vector2.ZERO and _look_velocity.length_squared() < 1e-6:
			_look_velocity = Vector2.ZERO
	if _look_velocity != Vector2.ZERO:
		if _apply_look(_look_velocity * delta):
			_look_velocity.y = 0.0


func _apply_look(delta: Vector2) -> bool:
	eye.rotation.y -= delta.x
	var raw_pitch := eye.rotation.x - delta.y
	var clamped := clampf(raw_pitch, -PITCH_LIMIT, PITCH_LIMIT)
	eye.rotation.x = clamped
	return not is_equal_approx(raw_pitch, clamped)


func step(delta: float, stick: Vector2, sprint := false) -> void:
	if stick != Vector2.ZERO:
		leave()
		_route.clear()
	if _time < SIT_SECONDS:
		_frame(_time + delta)
	if seated or NavigationServer3D.map_get_iteration_id(get_navigation_map()) == 0:
		return
	var here := body.global_position
	var heading := Vector3(stick.x, 0, stick.y).rotated(Vector3.UP, eye.global_rotation.y)
	while moving and here.distance_to(_route[0]) < 0.001:
		_route.remove_at(0)
		if not moving:
			stop()
			arrived.emit()
			return
	if moving:
		heading = here.direction_to(_route[0])
		if _route.size() == 1:
			heading *= minf(1, sqrt(2 * here.distance_to(_route[0]) / (SPEED * EASE)))
	# Ease walking and Shift independently so both can finish in the same quarter second.
	var sprinting := sprint and stick != Vector2.ZERO
	_sprint_progress = move_toward(_sprint_progress, 1.0 if sprinting else 0.0, delta / EASE)
	_sprint_fov_progress = move_toward(_sprint_fov_progress, 1.0 if sprinting else 0.0,
		delta / (SPRINT_FOV_IN_SECONDS if sprinting else SPRINT_FOV_OUT_SECONDS))
	_velocity = _velocity.move_toward(heading * SPEED, SPEED * delta / EASE)
	var pace := velocity
	if pace.is_zero_approx():
		return
	if moving:
		body.global_position = here.move_toward(_route[0], pace.length() * delta)
	else:
		var motion := pace * minf(delta, 0.1)
		var steps := maxi(1, ceili(motion.length() / MAX_STEP))
		var point := here
		for i in steps:
			point = NavigationServer3D.map_get_closest_point(get_navigation_map(), point + motion / steps)
		body.global_position = point
	var moved := here.distance_to(body.global_position)
	_stride += moved
	if _stride >= 0.72:
		_stride -= 0.72
		var step_dt := delta if moving else minf(delta, 0.1)
		var actual_speed := pace.length()
		if not moving and step_dt > 0.0:
			actual_speed = minf(actual_speed, moved / step_dt)
		step_intensity = intensity_for_speed(actual_speed)
		footstep.emit(Floor.surface(body.global_position))


static func intensity_for_speed(speed: float) -> float:
	if speed <= SPEED:
		return lerpf(MIN_STEP_INTENSITY, WALK_INTENSITY, clampf(speed / SPEED, 0.0, 1.0))
	return lerpf(WALK_INTENSITY, 1.0, clampf((speed - SPEED) / (SPRINT_SPEED - SPEED), 0.0, 1.0))


func sit(camera: Camera3D, key: String) -> void:
	if seated:
		return
	stop()
	seated = true
	_standing_angles = eye.rotation
	_frame_to(body.global_transform.affine_inverse() * camera.global_transform, camera.fov)
	session.focus(key)


func leave() -> void:
	if not seated:
		return
	stop_look()
	seated = false
	_frame_to(Transform3D(Basis.from_euler(_standing_angles), STAND), fov)
	session.depart()


func _frame_to(target: Transform3D, degrees: float) -> void:
	duck_db = -6.0 if seated else 0.0
	duck_changed.emit(duck_db)
	_from = eye.transform
	_from_fov = eye.fov
	_to = target
	_to_fov = degrees
	_frame(0)


func _frame(elapsed: float) -> void:
	_time = SIT_SECONDS if session.reduced_motion else elapsed
	var t := smoothstep(0, SIT_SECONDS, _time)
	eye.position = _from.origin.lerp(_to.origin, t)
	var a := _from.basis.get_euler()
	var b := _to.basis.get_euler()
	eye.rotation = Vector3(lerpf(a.x, b.x, t), lerp_angle(a.y, b.y, t), 0)
	eye.fov = lerpf(_from_fov, _to_fov, t)
