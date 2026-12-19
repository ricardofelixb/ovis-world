extends SceneTree

# Synthetic only. The harness owns both the temporary project and its fake host.
const SessionState = preload("res://core/session.gd")
const Loader = preload("res://core/world_loader.gd")
const Atmosphere = preload("res://worlds/meridian/atmosphere.gd")
const AGENT := "conv:local:orbit"
var session: SessionState
var pending := 0
var trace := false
var output := ""
var index := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not FileAccess.file_exists("res://synthetic-only"):
		quit(2)
		return
	trace = args[0] == "trace"
	output = args[1]
	var loader := Loader.new()
	root.add_child(loader)
	loader.switch_to(&"meridian")
	var stage := loader.world
	var desk := loader.binder.stations[0].desk
	(desk.get_node("focus_camera") as Camera3D).make_current()
	var atmosphere := stage.get_node("Atmosphere") as Atmosphere
	atmosphere.capture(23.0, &"clear", true)
	session = root.get_node("Session") as SessionState
	session.graphics.select("high")
	session.graphics.apply(root, (stage.get_node("WorldEnvironment") as WorldEnvironment).environment)
	for i in 12:
		await RenderingServer.frame_post_draw
	if not trace:
		_save("idle")
	session.link.received.connect(_receive)
	session.start_desktop()
	var deadline := Time.get_ticks_msec() + 30000
	while not loader.binder.desk_for_agent(AGENT) and Time.get_ticks_msec() < deadline:
		await process_frame
	desk = loader.binder.desk_for_agent(AGENT)
	if not desk:
		quit(1)
		return
	(desk.get_node("focus_camera") as Camera3D).make_current()
	session.focus(AGENT)
	while Time.get_ticks_msec() < deadline:
		await RenderingServer.frame_post_draw
		if pending == 0:
			continue
		var stamp := pending
		pending = 0
		if stamp == 1:
			if desk.get_parent().get_meta(&"agent_key") != AGENT or not session.mirror.agents.has(AGENT) \
					or session.terminal_view.grid_size != Vector2i(120, 36):
				quit(1)
				return
			print("inject")
		elif trace:
			print("present ", stamp, " ", roundi(Time.get_unix_time_from_system() * 1000))
			if index == 100:
				break
		else:
			for i in 4:
				await RenderingServer.frame_post_draw
			_save(str(index) + "-night")
			atmosphere.capture(12.0, &"clear", true)
			for i in 10:
				await RenderingServer.frame_post_draw
			_save(str(index) + "-day")
			atmosphere.capture(23.0, &"clear", true)
			if index == args[0].to_int():
				break
			print("inject")
	if pending == 0 and index == (100 if trace else args[0].to_int()):
		session.focus("")
		quit(0)
	else:
		quit(1)


func _save(id: String) -> void:
	if root.get_texture().get_image().save_png(output.path_join(id + ".png")) != OK:
		quit(1)


func _receive(frame: Dictionary) -> void:
	if frame.type == "desk.terminal.grid":
		pending = 1
	elif frame.type == "desk.terminal.rows":
		if trace:
			for row: Dictionary in frame.rows:
				if row.index != 0:
					continue
				var text := ""
				if row.has("runs"):
					for run: Array in row.runs:
						text += str(run[1])
				else:
					for cell: Dictionary in row.cells:
						text += str(cell.text)
				index = text.get_slice(":", 0).to_int()
				pending = text.get_slice(":", 1).to_int()
		else:
			index += 1
			pending = 2
