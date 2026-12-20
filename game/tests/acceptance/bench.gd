extends "res://core/perf/bench.gd"

const Desktop = preload("res://core/interaction/desktop.gd")
const Loader = preload("res://core/world_loader.gd")
const PATHS: Dictionary[String, String] = {
	"arrival": "shot_arrival", "walk-to-desk": "shot_arrival", "orbit": "shot_arrival",
	"desk-focus": "focus_camera", "reading-rain": "shot_reading_room", "dusk-transition": "shot_meridian",
}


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
	var app := preload("res://main.tscn").instantiate()
	view.add_child(app)
	var loader := app.get_node("WorldLoader") as Loader
	var room := loader.world
	assert(room.scene_file_path == "res://worlds/meridian/meridian.tscn")
	for child in room.get_children():
		if child is Desktop:
			while not (child as Desktop).lift.done:
				await process_frame
	while session.link.host_state != "connected" or session.mirror.agents.size() != 3:
		await process_frame
	print("CHILD ", session._launcher.pid)
	session.graphics.select(args[0])
	session.graphics.apply(view, view.find_world_3d().environment)
	var sky := room.get_node("Atmosphere") as Shots.Atmosphere
	var out := args[3]
	# The synthetic Survey stream goes to p1, not the first alphabetical seat.
	var key := "conv:local:orbit"
	var desk := loader.binder.desk_for_agent(key)
	assert(desk and loader.binder.stations.size() == 12)
	for path: String in PATHS:
		var source := desk if path == "desk-focus" else room
		var camera := source.find_child(PATHS[path], true, false) as Camera3D
		var start := camera.global_transform
		camera.make_current()
		sky.capture(12.0 if path == "dusk-transition" else 23.0, &"rain" if path == "reading-rain" else &"clear", false)
		if path in ["orbit", "desk-focus"]:
			if path == "orbit":
				camera.global_position = desk.global_position + Vector3(0, 1.65, 3)
			session.focus(key)
			while session.terminal_view.grid_size == Vector2i.ZERO:
				await process_frame
		_samples.clear()
		_totals.clear()
		_warnings.clear()
		await _measure(view, camera, path, "meridian", desk)
		assert(view.get_camera_3d() == camera and session.link.host_state == "connected")
		if path in ["orbit", "desk-focus"]:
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
