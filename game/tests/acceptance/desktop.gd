extends SceneTree

const Desktop = preload("res://core/interaction/desktop.gd")
const Loader = preload("res://core/world_loader.gd")
const SessionState = preload("res://core/session.gd")
const Atmosphere = preload("res://worlds/meridian/atmosphere.gd")
var session: SessionState
var loader: Loader
var controls: Desktop
var args := OS.get_cmdline_user_args()
var view: Viewport
var _dropped_reply: WeakRef


func _initialize() -> void:
	# The QA driver depends on assertions and isolates both process homes.
	# Never replay its synthetic gestures in an exported desktop session.
	if not OS.is_debug_build() or not OS.has_environment("STOP_FILE") or args.is_empty():
		quit(1)
		return
	_run.call_deferred()


func _run() -> void:
	session = root.get_node("Session") as SessionState
	view = root
	if args[0] != "observe":
		var fixed := SubViewport.new()
		fixed.size = Vector2i(1280, 720) if args[0] == "soak" else Vector2i(2560, 1440)
		fixed.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		root.add_child(fixed)
		view = fixed
	var app := preload("res://main.tscn").instantiate()
	view.add_child(app)
	loader = app.get_node("WorldLoader") as Loader
	assert(loader.world.scene_file_path == "res://worlds/meridian/meridian.tscn")
	for child in loader.world.get_children():
		if child is Desktop:
			controls = child
	controls.terminal.mic.stream = null
	(loader.world.get_node("Atmosphere") as Atmosphere).capture(23.0, &"clear", false)
	while not controls.lift.done or session.link.host_state != "connected" or session.mirror.agents.is_empty():
		await process_frame
	print("CHILD ", session._launcher.pid)
	if args[0] == "observe":
		await _observe()
	elif args[0] == "soak":
		await _soak()
	else:
		if args[0] == "speech-drop":
			# Losing focus hides the caption before the speaker finishes fading.
			controls.caption.visibility_changed.connect(func() -> void:
				if not controls.caption.visible:
					_dropped_reply = weakref(controls.caption.speaker.get_stream_playback()))
		await _exercise()
	print("CLOSING")
	root.close_requested.emit()


func _finalize() -> void:
	if args and args[0] == "speech-drop":
		assert(_dropped_reply and not _dropped_reply.get_ref(), "mixer must release the dropped reply before exit")


func _exercise() -> void:
	assert(false, "Unknown exercise")


# Only per-run salted comparisons leave memory. No live focus or finish receipts.
func _observe() -> void:
	var salt := OS.get_environment("RUN_SALT")
	while not FileAccess.file_exists(OS.get_environment("STOP_FILE")):
		assert(session.focused_agent_key.is_empty() and not salt.is_empty())
		var rows: Array[String] = []
		var machines: Array[String] = []
		for pc: Dictionary in session.mirror.machines.values():
			if pc.state == "connected":
				machines.append((salt + str(pc.id)).sha256_text())
		for row: Dictionary in session.mirror.agents.values():
			if row.freshness == "live":
				var identity := "%s:%s:%s" % [row.machineId, row.paneId, row.terminalId]
				rows.append((salt + identity).sha256_text() + ":" + row.attention)
		print("WORLD ", JSON.stringify([machines, rows, loader.binder.needs_you]))
		await create_timer(0.5).timeout


func _soak() -> void:
	assert(RenderingServer.get_current_rendering_method() == "forward_plus")
	var key := "conv:local:orbit"
	var desk := loader.binder.desk_for_agent(key)
	assert(session.mirror.agents.size() == 3 and loader.binder.needs_you == 1)
	assert(controls.walk.go(desk.to_global(Vector3.BACK * 1.5)))
	while controls.walk.moving:
		await physics_frame
	controls.walk.eye.look_at(desk.global_position + Vector3.UP)
	session.focus(key)
	assert(session.focused_agent_key == key)
	while session.terminal_view.grid_size == Vector2i.ZERO:
		await process_frame
	var start := Time.get_ticks_usec() + 30000000
	var until := start + args[1].to_int() * 1000000
	var next := start
	var frames := PackedInt64Array()
	var last := Time.get_ticks_usec()
	while last < until:
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		frames.append(now - last)
		last = now
		if now < next:
			continue
		assert(session._launcher.pid > 0 and session.link.host_state == "connected")
		assert(session.mirror.agents.size() == 3 and loader.binder.needs_you == 1)
		frames.sort()
		print("SAMPLE ", JSON.stringify({"seconds": (now - start) / 1000000.0, "frames": frames.size(),
			"static": OS.get_static_memory_usage(), "median": frames[frames.size() / 2] / 1000.0,
			"p95": frames[floori(frames.size() * 0.95)] / 1000.0}))
		frames.clear()
		next = mini(until, next + 30000000)
		assert(session.focused_agent_key.is_empty() or session.terminal_view.grid_size != Vector2i.ZERO)
		session.focus("" if session.focused_agent_key else key)
