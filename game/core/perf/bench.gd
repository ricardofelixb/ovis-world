extends SceneTree

const Shots = preload("res://core/shots/shot_runner.gd")
const SessionState = preload("res://core/session.gd")
const FRAMES := 600
const WARMUP := 120

var _samples: Array[Vector2] = []
var _totals: Array[float] = []
var _warnings: Array[String] = []


func _initialize() -> void:
	await process_frame
	var args := OS.get_cmdline_user_args()
	var preset := args[0]
	var session := root.get_node("Session") as SessionState
	if preset not in session.graphics.ROWS or RenderingServer.get_current_rendering_method() != "forward_plus":
		printerr("Expected a valid desktop preset and Forward+")
		quit(1)
		return
	var dimensions := args[1].split("x")
	var view := SubViewport.new()
	view.size = Vector2i(dimensions[0].to_int(), dimensions[1].to_int())
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var hour := 23.0 if args[7] == "meridian" else 12.0
	var rain := args[2] == "reading-rain"
	var dusk := args[2] == "dusk-transition"
	var camera := Shots.prepare(view, session, {"world": args[7], "atmosphere": rain or dusk,
		"camera": "shot_reading_room" if rain else ("shot_meridian" if dusk else "shot_arrival"),
		"preset": preset, "fixture": "desk", "seed": 41, "time": 12.0 if dusk else hour,
		"weather": "rain" if rain else "clear", "reduced_motion": false})
	if not camera:
		quit(1)
		return
	if args[7] == "testbench":
		session.graphics.select(preset)
		session.graphics.apply(view, view.find_world_3d().environment)
	await _measure(view, camera, args[2], args[7])
	quit(_write_results(args))


func _measure(view: SubViewport, camera: Camera3D, path: String, world: String, subject: Node3D = null) -> void:
	var rid := view.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var start := camera.global_position
	if not subject:
		subject = view.find_child("desk_slot_*", true, false) as Node3D
	var desk := subject.global_position + Vector3.UP
	var sky := view.find_child("Atmosphere", true, false) as Shots.Atmosphere
	var last := 0
	for frame in range(-WARMUP, FRAMES):
		var t := maxf(frame, 0) / (FRAMES - 1)
		match path:
			"orbit": camera.global_position = desk + Vector3(0, 0.65, 3).rotated(Vector3.UP, t * TAU)
			"walk-to-desk", "reading-rain": camera.global_position = start.lerp(desk + Vector3(0, 0.65, 1), t)
			"arrival": camera.global_position = start + Vector3.FORWARD * t
			"dusk-transition": sky.dusk(t)
		if path not in ["arrival", "dusk-transition", "desk-focus"] or world == "testbench":
			camera.look_at(desk)
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		if frame >= 0:
			var cpu := RenderingServer.viewport_get_measured_render_time_cpu(rid)
			var gpu := RenderingServer.viewport_get_measured_render_time_gpu(rid)
			if gpu <= 0 and _warnings.is_empty():
				_warnings.append("GPU timestamps unavailable; CPU-only for affected frames")
			_totals.append((now - last) / 1000.0)
			_samples.append(Vector2(cpu, gpu))
		last = now


func _write_results(args: PackedStringArray) -> Error:
	var csv := FileAccess.open(args[3].path_join("frames.csv"), FileAccess.WRITE)
	if not csv:
		return FileAccess.get_open_error()
	csv.store_line("frame,cpu_ms,gpu_ms,total_ms")
	for frame in FRAMES:
		var sample := _samples[frame]
		var gpu := str(sample.y) if sample.y > 0 else ""
		csv.store_csv_line(PackedStringArray([str(frame), str(sample.x), gpu, str(_totals[frame])]))
	csv.close()
	_totals.sort()
	var summary := {"world": args[7], "path": args[2], "preset": args[0], "resolution": args[1],
		"max_ms": _totals.back(),
		"frames": FRAMES, "commit": args[4], "machine": args[5], "kernel": args[6],
		"cpu": OS.get_processor_name(), "gpu": RenderingServer.get_video_adapter_name(),
		"driver": " ".join(OS.get_video_adapter_driver_info()), "warnings": _warnings,
		"backend": RenderingServer.get_current_rendering_driver_name()}
	for p: int in [50, 95, 99]:
		summary["p%d_ms" % p] = _totals[ceili(FRAMES * p / 100.0) - 1]
	var file := FileAccess.open(args[3].path_join("summary.json"), FileAccess.WRITE)
	if not file:
		return FileAccess.get_open_error()
	file.store_line(JSON.stringify(summary, "\t"))
	file.close()
	if args[2] == "dusk-transition" and summary.max_ms > 33.0:
		printerr("Dusk frame exceeded 33 ms: ", summary.max_ms)
		return FAILED
	if args[2] == "reading-rain" and summary.p99_ms > 16.7:
		printerr("Reading Room rain p99 exceeded 16.7 ms: ", summary.p99_ms)
		printerr("If the GPU was shared, compare base and change under similar load. ",
			"Rerun on the otherwise idle reference desktop for absolute p99.")
		return FAILED
	return OK
