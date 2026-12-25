extends SceneTree

const Walk = preload("res://core/interaction/walk.gd")
const SessionState = preload("res://core/session.gd")
const START := Vector3(0, 0, 5.1)
const DESK := Vector3(5.2, 0, -3.65)

class Host extends "res://core/link/link.gd":
	var frames: Array[Dictionary] = []
	func send(frame: Dictionary) -> void:
		frames.append(frame)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var session := root.get_node("Session") as SessionState
	var host := Host.new()
	session.link = host
	host.state = Host.State.READY
	var body := Node3D.new()
	root.add_child(body)
	body.position = START
	var eye := Camera3D.new()
	body.add_child(eye)
	var seat := Camera3D.new()
	root.add_child(seat)
	seat.position = DESK + Vector3(0, 1.2, 0.65)
	seat.rotation_degrees.x = -4.4
	seat.fov = 33
	var walk := Walk.new()
	root.add_child(walk)
	walk.setup(body, eye, preload("res://worlds/meridian/floor.gd").new())
	for frame in 6:
		await physics_frame
		await process_frame
	var steps: Array[String] = []
	var intensities: Array[float] = []
	walk.footstep.connect(steps.append)
	walk.footstep.connect(func(_surface: String) -> void: intensities.append(walk.step_intensity))
	for frame in 15:
		walk.step(1.0 / 60, Vector2.UP)
	assert(absf(body.position.z - 4.92) < 0.02, "quarter second ease")
	var z := body.position.z
	var walk_start := intensities.size()
	for frame in 60:
		walk.step(1.0 / 60, Vector2.UP)
	assert(is_equal_approx(z - body.position.z, 1.35), "manual walking speed")
	assert(intensities.size() > walk_start and is_equal_approx(intensities[-1], 0.55), "steady walk intensity")
	for frame in 66:
		walk.step(1.0 / 60, Vector2.UP, true)
	body.position = START
	z = body.position.z
	var sprint_start := intensities.size()
	for frame in 10:
		walk.step(0.1, Vector2.UP, true)
	assert(intensities.size() - sprint_start in [2, 3], "about 165 running steps a minute, even at 10 FPS")
	assert(is_equal_approx(z - body.position.z, 3.3), "full sprint at 10 FPS")
	assert(intensities.size() > sprint_start and is_equal_approx(intensities[-1], 1.0), "sprint step intensity")
	for frame in 16:
		walk.step(0.5, Vector2.UP, true)
	assert(is_equal_approx(body.position.z, -2.75), "board collision")
	# A single 33 cm projection here snaps sideways past the board's right edge.
	body.position.x = 1.5
	walk.step(0.5, Vector2.UP, true)
	assert(body.position.is_equal_approx(Vector3(1.5, 0, -2.75)), "no corner skip during a hitch")
	assert(not walk.go(DESK), "do not enter furniture")
	body.position = START
	assert(walk.go(DESK + Vector3.BACK * 1.5))
	var ticks := 0
	while walk.moving and ticks < 600:
		walk.step(1.0 / 60, Vector2.ZERO)
		assert(body.position.distance_to(Vector3(2.42, 0, 1.35)) > 0.65, "avoid fern")
		ticks += 1
	assert(body.position.distance_to(DESK + Vector3.BACK * 1.5) < 0.01)
	print("approach ", ticks / 60.0, "s")
	walk.sit(seat, "fixture:desk")
	walk.step(0.3, Vector2.ZERO)
	assert(is_equal_approx(eye.position.y, 1.425) and walk.duck_db == -6)
	walk.step(0.3, Vector2.ZERO)
	assert(eye.global_transform.is_equal_approx(seat.global_transform) and eye.fov == 33)
	walk.step(0.1, Vector2.DOWN)
	walk.step(0.6, Vector2.ZERO)
	assert(eye.position.is_equal_approx(Vector3.UP * 1.65) and walk.duck_db == 0)
	assert(host.frames == [{"v": 1, "type": "focus.set", "agent_key": "fixture:desk"},
		{"v": 1, "type": "focus.set", "agent_key": null}])
	session.reduced_motion = true
	walk.sit(seat, "fixture:desk")
	assert(eye.global_transform.is_equal_approx(seat.global_transform))
	walk.leave()
	assert(eye.position.y > 1.64)
	body.position = START
	var slow_start := intensities.size()
	for frame in 90:
		walk.step(1.0 / 60, Vector2(0, -0.5))
	assert(intensities.size() > slow_start and intensities[-1] >= 0.25 and intensities[-1] <= 0.45,
		"slow ease step intensity")
	host.state = Host.State.STOPPED
	quit()
