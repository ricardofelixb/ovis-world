extends SceneTree

const Loader = preload("res://core/world_loader.gd")
const SessionState = preload("res://core/session.gd")
const Link = preload("res://core/link/link.gd")
const AGENT := "conv:local:lunar"
var welcomes := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var session := root.get_node("Session") as SessionState
	var loader := Loader.new()
	root.add_child(loader)
	loader.switch_to(&"testbench")
	var first := loader.world
	# A distinct arrival and scene id without shipping a second production world.
	var alternate := PackedScene.new()
	var room := (load(first.scene_file_path) as PackedScene).instantiate() as Node3D
	room.position.x = 10
	alternate.pack(room)
	room.free()
	alternate.take_over_path("res://worlds/alternate/alternate.tscn")

	var link := session.link
	var mirror := session.mirror
	var view := session.terminal_view
	link.received.connect(func(frame: Dictionary) -> void:
		if frame.type == "welcome":
			welcomes += 1
	)
	var bootstrap := OS.read_string_from_stdin().strip_edges().split(" ")
	link.connect_local(bootstrap[0].to_int(), bootstrap[1])
	process_frame.connect(link.poll)
	while not mirror.agents.has(AGENT):
		await process_frame
	session.focus(AGENT)
	# The fake host advances to 'done' only after observing the attach.
	while mirror.agents[AGENT].attention != "done":
		await process_frame
	var before := mirror.rev
	var started := Time.get_ticks_msec()
	await loader.switch_to(&"alternate")
	var elapsed := Time.get_ticks_msec() - started
	var desk := loader.world.get_node("desk_slot_reading_room")
	if is_instance_valid(first) or loader.user.global_position.x != 10 or elapsed < 300 \
			or str(desk.get_meta(&"agent_key")) != AGENT:
		push_error("The world, arrival, fade or desk did not switch")
		quit(1)
		return
	print("switched")
	while mirror.rev <= before:
		await process_frame
	var kept: bool = session.link == link and session.mirror == mirror and welcomes == 1 \
		and link.state == Link.State.READY and session.focused_agent_key == AGENT \
		and session.terminal_view == view and view.is_inside_tree() \
		and mirror.agents[AGENT].attention == "working"
	print("welcomes=%d rev=%d->%d switch=%dms kept=%s" % [welcomes, before, mirror.rev, elapsed, kept])
	process_frame.disconnect(link.poll)
	link.stop()
	quit(0 if kept else 1)
