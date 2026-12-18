extends SceneTree

const Launcher = preload("res://platform/companion_launcher.gd")
const Link = preload("res://core/link/link.gd")
const TESTBENCH := "res://worlds/testbench/testbench.tscn"
var launcher: Launcher
var reconnected := false
var snapshots := 0
var reply := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if ResourceLoader.exists(TESTBENCH):
		var scene := load(TESTBENCH) as PackedScene
		root.add_child(scene.instantiate())
	launcher = Launcher.new()
	root.add_child(launcher)
	launcher.link.received.connect(_receive)
	launcher.link.state_changed.connect(_state)
	var deadline := Time.get_ticks_msec() + 11000
	var first := -1
	while Time.get_ticks_msec() < deadline:
		await process_frame
		var link := launcher.link
		if link.state != Link.State.READY or link.mirror.needs_snapshot:
			continue
		var row: Dictionary = link.mirror.agents.get("conv:local:lunar", {})
		if first < 0 and row.get("attention") == "working":
			first = launcher.pid
			print("ready ", first)
		elif row.get("attention") == "done" and first == launcher.pid:
			snapshots = 0
			if OS.kill(first) != OK:
				break
			first = 0
		elif first == 0 and reconnected and snapshots > 0 and row.get("attention") == "done":
			if not _benchmark(link):
				break
			print("rebuilt ", launcher.pid)
			if OS.get_cmdline_user_args().has("kill"):
				return
			await create_timer(0.1).timeout
			quit(0)
			return
	push_error("Lifecycle failed in state %s" % launcher.link.status())
	quit(1)


func _state() -> void:
	if launcher.link.status() == "Reconnecting":
		reconnected = true


func _receive(frame: Dictionary) -> void:
	if frame.type == "world.snapshot":
		snapshots += 1
	if frame.type == "heartbeat":
		reply = str(frame.get("id", ""))


# Poll without a render-frame sleep to measure the IPC trip itself.
func _benchmark(link: Link) -> bool:
	var samples: Array[int] = []
	for i in 100:
		var start := Time.get_ticks_usec()
		link.send({"v": 1, "type": "heartbeat", "id": str(i)})
		while reply != str(i):
			link.poll()
			if Time.get_ticks_usec() - start > 100000:
				return false
		samples.append(Time.get_ticks_usec() - start)
	samples.sort()
	print("IPC p95: ", samples[94], " us")
	return samples[94] < 2000
