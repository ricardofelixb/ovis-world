extends SceneTree

const Loader = preload("res://core/world_loader.gd")
const SessionState = preload("res://core/session.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var session := root.get_node("Session") as SessionState
	var loader := Loader.new()
	root.add_child(loader)
	loader.switch_to(&"testbench")
	var desk := loader.binder
	var bootstrap := OS.read_string_from_stdin().strip_edges().split(" ")
	session.link.connect_local(bootstrap[0].to_int(), bootstrap[1])
	process_frame.connect(session.link.poll)
	while session.mirror.agents.is_empty():
		await process_frame
	match bootstrap[2]:
		"night-shift":
			assert(desk.cues.raised and desk.board.header == "NEED YOU 1")
			desk.board.move(2)
			desk.board.activate()
			assert(desk.cues.pose == &"done-unseen" and desk.board.news.contains("SHIPPED"))
			print("called")
			await create_timer(0.1).timeout
			for i in 2:
				session.focus(session.desk_agent_key)
				session.focus("")
			await create_timer(0.3).timeout
			assert(desk.cues.pose == &"done-unseen", "403 does not imply seen")
			print("other-client")
			while desk.cues.pose != &"idle":
				await process_frame
		"reconnect":
			assert(desk.cues.steam)
			print("advance")
			while desk.board.header != "RECONNECTING":
				await process_frame
			assert(not desk.cues.steam)
			while desk.cues.pose != &"done-unseen":
				await process_frame
		"helpers":
			assert(desk.rack.units == 1)
			print("advance")
			while desk.rack.units != 0:
				await process_frame
	process_frame.disconnect(session.link.poll)
	session.link.stop()
	quit()
