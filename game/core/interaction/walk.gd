extends NavigationRegion3D

signal footstep(surface: String)
signal arrived
signal duck_changed(db: float)

const FloorPlan = preload("res://worlds/shared/floor_plan.gd")
const SessionState = preload("res://core/session.gd")
const SPEED := 1.35
const SPRINT_SPEED := 3.3
const WALK_INTENSITY := 0.55
const MIN_STEP_INTENSITY := 0.15
const EASE := 0.25
# A jogger needs three or four steps to reach pace and a couple to pull up.
const RUN_UP_SECONDS := 1.1
const RUN_DOWN_SECONDS := 0.7
const RUN_EASE := 0.8
# Metres per step. Full pace lands 165 steps a minute, a relaxed walk 110.
const SHUFFLE_STEP := 0.5
const WALK_STEP := 0.74
const RUN_STEP := 1.2
const WALK_TO_RUN := Vector2(1.9, 2.5) # Speeds between which a walk turns into a run.
# Share of each running step with a foot on the floor. The rest is flight.
const CONTACT := 0.66
const RUN_HEAVE := 0.65 # Half of gravity times the squared 0.364 s step time.
const WALK_HEAVE := 0.016
const WALK_SWAY := 0.02
const RUN_SWAY := 0.012
const RUN_SURGE := 0.008
const WALK_ROLL := 0.004
const RUN_ROLL := 0.007
# A fixed screen exaggerates head motion that eyes and balance cancel in life.
const HEAD_MOTION := 0.65
const PACE_SMOOTH := 11.0
const STEP_JITTER := 0.03
const HEAVE_JITTER := 0.08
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
var floor_plan: FloorPlan
var fov := 80.0
var seated := false # Desk visit with terminal focus.
var resting := false # Player-only seat; keep the feet on the navigation mesh.
var duck_db := 0.0
var step_intensity := WALK_INTENSITY
var foot := 1 # The foot that landed last, 0 left or 1 right.
var standing: bool:
	get: return not seated and not resting and _time >= SIT_SECONDS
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
var _pace := 0.0
var _phase := 0.5 # Progress from one landing to the next. Standing is mid-step.
var _planted := true
var _ran := false # Whether the last landing was at a run.
var _side := 1.0 # Follows foot, but only where the sway crosses zero.
var _sway := 0.0
var _step_scale := 1.0
var _heave_scale := 1.0
var _rng := RandomNumberGenerator.new()
var _standing_angles := Vector3.ZERO
var _from: Transform3D
var _to: Transform3D
var _from_fov: float
var _to_fov: float
var _time := SIT_SECONDS
var _returning_from_rest := false
@onready var session := get_node("/root/Session") as SessionState


func setup(user: Node3D, camera: Camera3D, plan: FloorPlan = null) -> void:
	floor_plan = plan if plan else FloorPlan.new()
	navigation_mesh = floor_plan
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
	var waypoints := floor_plan.exit_waypoint(start, point)
	if not waypoints.is_empty():
		_route.append_array(waypoints)
		start = waypoints[-1]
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
	if standing and _pace > 0.0:
		_level()
	_pace = 0.0
	_phase = 0.5
	_planted = true
	_side = _foot_side()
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
		if _returning_from_rest:
			return # Finish lifting the eye off the cushion before moving the feet.
	if seated or resting or NavigationServer3D.map_get_iteration_id(get_navigation_map()) == 0:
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
	var sprinting := sprint and stick != Vector2.ZERO
	var run_seconds := RUN_UP_SECONDS if sprinting else RUN_DOWN_SECONDS
	_sprint_progress = move_toward(_sprint_progress, 1.0 if sprinting else 0.0, delta / run_seconds)
	_sprint_fov_progress = move_toward(_sprint_fov_progress, 1.0 if sprinting else 0.0, delta / run_seconds)
	# Momentum makes a run slower to stop or turn than a walk.
	_velocity = _velocity.move_toward(heading * SPEED, SPEED * delta / lerpf(EASE, RUN_EASE, sprint_blend))
	var pace := velocity
	if pace.is_zero_approx():
		_stride(delta, 0.0, 0.0)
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
	var step_dt := delta if moving else minf(delta, 0.1)
	_stride(delta, moved, minf(pace.length(), moved / step_dt) if step_dt > 0.0 else 0.0)


static func step_length(speed: float) -> float:
	if speed <= SPEED:
		return lerpf(SHUFFLE_STEP, WALK_STEP, clampf(speed / SPEED, 0.0, 1.0))
	return lerpf(WALK_STEP, RUN_STEP, clampf((speed - SPEED) / (SPRINT_SPEED - SPEED), 0.0, 1.0))


# Height through one running step, landing at 0. The leg pushes back as a half
# sine while the foot is down, then the body flies a parabola to the next landing.
static func run_height(phase: float) -> float:
	if phase < CONTACT:
		return RUN_HEAVE * (phase * (CONTACT - phase) - CONTACT / PI * sin(PI * phase / CONTACT))
	return RUN_HEAVE * (phase - CONTACT) * (1.0 - phase)


# Move the feet by the ground really covered, so sound and camera share each landing.
func _stride(delta: float, moved: float, speed: float) -> void:
	if _pace == 0.0 and speed == 0.0:
		return
	_pace = lerpf(_pace, speed, 1.0 - exp(-PACE_SMOOTH * delta))
	_phase += moved / (step_length(_pace) * _step_scale)
	if _phase >= 1.0:
		_phase = fposmod(_phase, 1.0)
		_step_scale = 1.0 + _rng.randf_range(-STEP_JITTER, STEP_JITTER)
		_heave_scale = 1.0 + _rng.randf_range(-HEAVE_JITTER, HEAVE_JITTER)
		_land(intensity_for_speed(speed))
		_ran = speed > WALK_TO_RUN.x
		_side = _foot_side()
	if speed > 0.0:
		_planted = false
	elif not _planted and _pace < 0.5 * SPEED:
		# A runner's trailing foot comes down beside the other one. After a walk
		# that late step sounds like somebody following.
		_planted = true
		if _ran and _phase > 0.25:
			_land(MIN_STEP_INTENSITY)
	if _pace < 0.01 and speed == 0.0:
		_pace = 0.0
		_phase = 0.5
		_side = _foot_side()
	if _time < SIT_SECONDS:
		_sway = 0.0
		return
	_sway = move_toward(_sway, 1.0, delta / EASE)
	if _pace == 0.0 or session.reduced_motion:
		_level()
	else:
		_pose()


func _land(intensity: float) -> void:
	foot = 1 - foot
	step_intensity = intensity
	footstep.emit(floor_plan.surface(body.global_position) if floor_plan else "oak")


func _foot_side() -> float:
	return 1.0 if foot == 1 else -1.0


func _pose() -> void:
	var run := smoothstep(WALK_TO_RUN.x, WALK_TO_RUN.y, _pace)
	var stroll := (1.0 - run) * minf(_pace / SPEED, 1.0)
	var side := _side * sin(PI * _phase)
	# Walking vaults over a straight leg, lowest just after the heel lands.
	var height := run * _heave_scale * run_height(_phase) - stroll * WALK_HEAVE * cos(TAU * (_phase - 0.06))
	var offset := Vector3(side * (run * RUN_SWAY + stroll * WALK_SWAY), height, run * RUN_SURGE * sin(TAU * _phase))
	var amount := HEAD_MOTION * _sway
	eye.position = STAND + offset.rotated(Vector3.UP, eye.rotation.y) * amount
	eye.rotation.z = -side * (run * RUN_ROLL + stroll * WALK_ROLL) * amount


func _level() -> void:
	eye.position = STAND
	eye.rotation.z = 0.0


static func intensity_for_speed(speed: float) -> float:
	if speed <= SPEED:
		return lerpf(MIN_STEP_INTENSITY, WALK_INTENSITY, clampf(speed / SPEED, 0.0, 1.0))
	return lerpf(WALK_INTENSITY, 1.0, clampf((speed - SPEED) / (SPRINT_SPEED - SPEED), 0.0, 1.0))


func rest(approach_point: Vector3, view: Transform3D) -> void:
	if not standing:
		return
	stop()
	body.global_position = approach_point
	resting = true
	_frame_to(body.global_transform.affine_inverse() * view, fov)


func sit(camera: Camera3D, key: String) -> void:
	if seated or resting:
		return
	stop()
	seated = true
	_standing_angles = eye.rotation
	duck_db = -6.0
	duck_changed.emit(duck_db)
	_frame_to(body.global_transform.affine_inverse() * camera.global_transform, camera.fov)
	session.focus(key)


func leave() -> void:
	if resting:
		stop_look()
		resting = false
		_frame_to(Transform3D(eye.basis, STAND), fov, true)
	elif seated:
		stop_look()
		seated = false
		duck_db = 0.0
		duck_changed.emit(duck_db)
		_frame_to(Transform3D(Basis.from_euler(_standing_angles), STAND), fov)
		session.depart()


func _frame_to(target: Transform3D, degrees: float, returning_from_rest := false) -> void:
	_returning_from_rest = returning_from_rest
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
