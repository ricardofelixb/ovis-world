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
const MAX_STEP := 0.125 # Half a floor cell so the nearest edge stays on this side.
const STAND := Vector3.UP * 1.65
const SIT_SECONDS := 0.6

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
var velocity: Vector3:
	get: return _velocity
var _route := PackedVector3Array()
var _velocity := Vector3.ZERO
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


# Use the same reachable endpoint as a walk, without advancing the stride.
func visit(point: Vector3, facing: Vector3) -> bool:
	if not go(point):
		return false
	body.global_position = _route[-1]
	stop()
	# Tab can interrupt the return from a previous seat. Save a standing
	# view of this target, not that intermediate camera, for the next exit.
	_time = SIT_SECONDS
	eye.position = STAND
	eye.look_at(facing)
	eye.fov = fov
	arrived.emit()
	if seated:
		_frame(SIT_SECONDS)
	return true


func stop() -> void:
	_route.clear()
	_velocity = Vector3.ZERO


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
	if not seated and _time >= SIT_SECONDS:
		eye.rotation.y -= delta.x
		eye.rotation.x = clampf(eye.rotation.x - delta.y, -1.4, 1.4)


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
	var speed := SPRINT_SPEED if sprint and stick != Vector2.ZERO else SPEED
	_velocity = _velocity.move_toward(heading * speed, speed * delta / EASE)
	if _velocity.is_zero_approx():
		return
	if moving:
		body.global_position = here.move_toward(_route[0], _velocity.length() * delta)
	else:
		var motion := _velocity * minf(delta, 0.1)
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
		var actual_speed := _velocity.length() if moving else (
			minf(_velocity.length(), moved / step_dt) if step_dt > 0.0 else _velocity.length())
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


func conversation(camera: Camera3D, enabled: bool) -> void:
	if not seated:
		return
	var target := camera.global_transform
	var degrees := camera.fov
	if enabled:
		# Pull back along the desk, keeping both the glass and the far stool in shot.
		target = camera.get_parent_node_3d().global_transform * Transform3D(
			Basis(Vector3.RIGHT, deg_to_rad(-9)), Vector3(0.22, 1.23, 0.86))
		var aspect := eye.get_viewport().get_visible_rect().size.aspect()
		degrees = maxf(46, rad_to_deg(2 * atan(0.72 / aspect)))
	_frame_to(body.global_transform.affine_inverse() * target, degrees)


func leave() -> void:
	if not seated:
		return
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
