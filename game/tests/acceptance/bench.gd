extends "res://core/perf/bench.gd"

const Desktop = preload("res://core/interaction/desktop.gd")
const Loader = preload("res://core/world_loader.gd")
const TimeOfDay = preload("res://worlds/shared/time_of_day.gd")
const PATHS: Dictionary[String, String] = {
	"arrival": "shot_arrival", "walk-to-desk": "shot_arrival", "orbit": "shot_arrival",
	"desk-focus": "focus_camera", "reading-rain": "shot_reading_room", "dusk-transition": "shot_meridian",
	"pan": "", "floor-tour": "shot_arrival",
}
const SELVA_PATHS: Dictionary[String, String] = {
	"arrival": "shot_arrival", "walk-to-desk": "shot_arrival", "orbit": "shot_arrival",
	"desk-focus": "focus_camera", "reading-rain": "shot_veranda", "dusk-transition": "shot_arrival",
	"pan": "", "floor-tour": "shot_arrival",
}
# Variants that isolate the cause of a slow pan. "all" skips them.
const PAN_VARIANTS := ["pan-mouse", "pan-no-blur"]
# A fixed step turns every run the same distance, whatever its frame rate, and is
# large enough to keep motion blur on.
const PAN_STEP := 1.0 / 120
# X/Z stops around the whole floor.
const TOUR: Array[Vector2] = [
	Vector2(-23.6, -5.6), Vector2(-23.6, 3.7), Vector2(-17, 3.7), Vector2(-12.8, 4.5), # library to salon
	Vector2(-7.95, 4.5), Vector2(-7.95, -1.2), Vector2(-7.05, -1.2), Vector2(-7.05, 4.5), # in and out of the studio
	Vector2(-0.6, 4.4), Vector2(0, -1.2), Vector2(13.2, -1.2), # lobby and team room
	Vector2(13.2, 4.4), Vector2(2, 4.4), # past the east bay, then back along the gallery
]
const SELVA_TOUR: Array[Vector2] = [
	Vector2(-23.6, -4.6), Vector2(-23.6, 3.6), Vector2(-19.6, 4.5), Vector2(-14.2, 4.5), # Bamboo Study to Salon
	Vector2(-12.9, 3.2), Vector2(-12.85, 2.2), Vector2(-11.4, -0.8), Vector2(-4.2, -0.8), # through doorway into Canopy Veranda
	Vector2(-0.75, -0.6), Vector2(-0.75, 3.6), Vector2(0.75, 3.6), Vector2(0.75, -0.6), # Arrival Runner loop
	Vector2(11.6, -0.8), Vector2(11.6, 2.4), Vector2(13.2, 2.4), Vector2(13.2, 3.6), # turn in front of the River Hall board
	Vector2(4.5, 3.6), # back along the River Hall south promenade
]
const TOUR_EYE := 1.65
# Look this far down the route, so corners turn the view instead of snapping it.
const TOUR_AHEAD := 2.0

const HOUR := 23.0

var _desktop: Desktop
var _turned := 0.0
var _blur := 0


func _initialize() -> void:
	await process_frame
	var args := OS.get_cmdline_user_args().slice(1)
	var session := root.get_node("Session") as SessionState
	assert(RenderingServer.get_current_rendering_method() == "forward_plus" and args[0] in session.graphics.ROWS)
	assert(_parse_options(args))
	var dimensions := args[1].split("x")
	var view := SubViewport.new()
	view.size = Vector2i(dimensions[0].to_int(), dimensions[1].to_int())
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var world_id := StringName(args[7])
	assert(world_id in [&"meridian", &"selva"])
	# Start on the preset and target world, as saved settings do. Switching later
	# drops warmed pipelines and adds hitches a player never sees.
	session.graphics.select(args[0])
	session.comfort.world = String(world_id)
	# Load at the hour the paths measure. Jumping from day to night later compiles
	# night shaders on the first walk to a desk, a hitch a player rarely sees.
	node_added.connect(func(node: Node) -> void:
		var clock: Variant = node.get("clock")
		if clock is TimeOfDay and (node.name == &"Atmosphere" or node.has_method(&"capture")):
			var tod: TimeOfDay = clock
			tod.set_override(HOUR))
	var app := preload("res://main.tscn").instantiate()
	view.add_child(app)
	var loader := app.get_node("WorldLoader") as Loader
	var room := loader.world
	assert(room.scene_file_path == "res://worlds/%s/%s.tscn" % [world_id, world_id])
	for child in room.get_children():
		if child is Desktop:
			_desktop = child
			while not _desktop.lift.done:
				await process_frame
	while session.link.host_state != "connected" or session.mirror.agents.size() != 3:
		await process_frame
	print("CHILD ", session._launcher.pid)
	var lod_threshold: float = session.graphics.ROWS[args[0]].lod_threshold
	assert(is_equal_approx(view.mesh_lod_threshold, lod_threshold), "Preset not applied")
	var sky := room.get_node("Atmosphere")
	var out := args[3]
	# The synthetic Survey stream goes to p1, not the first alphabetical seat.
	var key := "conv:local:orbit"
	var desk := loader.binder.desk_for_agent(key)
	assert(desk and loader.binder.stations.size() == 12)
	var world_paths: Dictionary[String, String] = SELVA_PATHS if world_id == &"selva" else PATHS
	var paths: Array = world_paths.keys() if args[2] == "all" else Array(args[2].split(","))
	for path: String in paths:
		assert(path in world_paths or path in PAN_VARIANTS)
		var panning := path.begins_with("pan")
		var source := desk if path == "desk-focus" else room
		var camera := _desktop.walk.eye if panning else source.find_child(world_paths[path], true, false) as Camera3D
		var start := camera.global_transform
		camera.make_current()
		sky.call(&"capture", 12.0 if path == "dusk-transition" else HOUR, &"rain" if path == "reading-rain" else &"clear", false)
		if panning or path in ["orbit", "desk-focus"]:
			if panning:
				_start_pan(path, desk.global_position + Vector3(0, 0, 3))
			elif path == "orbit":
				camera.global_position = desk.global_position + Vector3(0, 1.65, 3)
			session.focus(key)
			while session.terminal_view.grid_size == Vector2i.ZERO:
				await process_frame
		_samples.clear()
		_totals.clear()
		_warnings.clear()
		await _measure(view, camera, path, String(world_id), desk)
		assert(view.get_camera_3d() == camera and session.link.host_state == "connected")
		if panning:
			_finish_pan(path, session)
		if panning or path in ["orbit", "desk-focus"]:
			assert(session.focused_agent_key == key and session.terminal_view.grid_size != Vector2i.ZERO)
		camera.global_transform = start
		args[2] = path
		args[3] = out.path_join(path)
		assert(DirAccess.make_dir_recursive_absolute(args[3]) == OK)
		var result := _write_results(args)
		# At 4K the timing budgets are recorded, not a release gate.
		assert(result == OK or (args[1] == "3840x2160" and result == FAILED))
		print("MEASURED ", path)
	print("CLOSING")
	root.close_requested.emit()


# Stand still and turn through the player's own controls, so look easing, gaze
# and motion blur cost what they cost in play. The benchmark drives each step.
func _start_pan(path: String, at: Vector3) -> void:
	var session := root.get_node("Session") as SessionState
	_turned = 0.0
	_desktop.set_physics_process(false)
	_desktop.walk.arrive(Transform3D(Basis.IDENTITY, at))
	_blur = session.graphics.motion_blur
	if path == "pan-no-blur":
		session.graphics.set_motion_blur(0)
	if path != "pan-mouse":
		Input.action_press("look_right")


func _finish_pan(path: String, session: SessionState) -> void:
	# Fail rather than report a still camera as a fast pan.
	assert(absf(_turned - PAN_STEP * _desktop.walk.LOOK_SPEED * _frames) < 0.01)
	assert(_desktop._motion_blur.is_active() == (path != "pan-no-blur"))
	Input.action_release("look_right")
	session.graphics.set_motion_blur(_blur)
	_desktop.walk.stop()
	_desktop.set_physics_process(true)


static func _tour_point(distance: float, tour: Array[Vector2] = TOUR) -> Vector3:
	var left := distance
	for i in range(1, tour.size()):
		var leg := tour[i - 1].distance_to(tour[i])
		if left <= leg or i == tour.size() - 1:
			var spot := tour[i - 1].move_toward(tour[i], left)
			return Vector3(spot.x, TOUR_EYE, spot.y)
		left -= leg
	return Vector3.ZERO


# Constant speed, stopping short of the last stop so there is always a point ahead.
static func tour_pose(t: float, world: String = "meridian") -> Transform3D:
	var tour := SELVA_TOUR if world == "selva" else TOUR
	var length := 0.0
	for i in range(1, tour.size()):
		length += tour[i - 1].distance_to(tour[i])
	var walked := t * (length - TOUR_AHEAD)
	var eye := _tour_point(walked, tour)
	return Transform3D(Basis.looking_at(_tour_point(walked + TOUR_AHEAD, tour) - eye), eye)


func _pose(frame: int, camera: Camera3D, path: String, world: String, start: Vector3, desk: Vector3, sky: Node) -> void:
	if path == "floor-tour":
		camera.global_transform = tour_pose(maxf(frame, 0) / maxf(_frames - 1, 1), world)
		return
	if not path.begins_with("pan"):
		super(frame, camera, path, world, start, desk, sky)
		return
	# Warm up with one full turn so the first view of the room isn't measured.
	var step := PAN_STEP if frame >= 0 else TAU / (_desktop.walk.LOOK_SPEED * WARMUP)
	var yaw := camera.rotation.y
	if path == "pan-mouse":
		var mouse := InputEventMouseMotion.new()
		mouse.screen_relative.x = _desktop.walk.LOOK_SPEED * step / (_desktop._prefs.number("sensitivity") * 0.000025)
		camera.get_viewport().push_input(mouse, true)
	_desktop.advance(step)
	if frame >= 0:
		_turned += absf(angle_difference(yaw, camera.rotation.y))
