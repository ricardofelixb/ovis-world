extends SceneTree

const Lift = preload("res://core/arrival/lift.gd")
const Link = preload("res://core/link/link.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for scenario: String in ["cold", "healthy", "offline", "core-reconnected"]:
		var online := scenario in ["healthy", "core-reconnected"]
		var link := Link.new()
		link.state = Link.State.STARTING
		var room := Node3D.new()
		root.add_child(room)
		var body := Node3D.new()
		body.position.z = 5.1
		room.add_child(body)
		var eye := Camera3D.new()
		body.add_child(eye)
		eye.position.y = 1.65
		var lift := Lift.new()
		room.add_child(lift)
		lift.start(room, body, eye, link)
		lift.advance(0.4)
		assert(lift.floor_number == 1)
		if scenario == "cold":
			lift.advance(1.81)
			assert(lift.status.text == "Connecting" and lift.floor_number == 1)
			link.state = Link.State.RECONNECTING
			lift.advance(1.34)
			assert(lift.status.text == Lift.RETRY and lift.done, "do not postpone opening on cold starts")
			room.free()
			continue
		link.receive({"v": 1, "type": "welcome", "major": 1, "protocol": "ovis-world-ipc"})
		lift.advance(0.35)
		assert(lift.floor_number == 1 and lift.status.text == "Connecting")
		if scenario == "core-reconnected":
			link.receive({"v": 1, "type": "link.state", "state": "herdr-core not found"})
			lift.advance(0)
			assert(lift.status.text == "herdr-core not found")
		if online:
			link.receive({"v": 1, "type": "link.state", "state": "connecting"})
			lift.advance(0.8)
			assert(lift.status.text == "Connecting", "a slow first role acknowledgement is not a retry")
			link.receive({"v": 1, "type": "link.state", "state": "connected"})
			lift.advance(0.4)
			assert(lift.floor_number == 1 and lift.status.text == "Connecting")
			link.receive({"v": 1, "type": "world.snapshot", "rev": 1, "agents": {}, "machines": {}})
		else:
			for state: String in ["Ovis needs a token", "Ovis not configured"]:
				link.receive({"v": 1, "type": "link.state", "state": state})
				lift.advance(0)
				assert(lift.status.text == state)
			link.receive({"v": 1, "type": "world.snapshot", "rev": 0, "agents": {}, "machines": {}})
			link.receive({"v": 1, "type": "link.state", "state": "reconnecting"})
		lift.advance(0.4)
		assert(lift.floor_number == 1 and lift._digits.text == "01")
		if online:
			assert("M  E  R" in lift.status.text)
		if not online:
			assert(lift.status.text == "Ovis unreachable, retrying")
		for tick in 180:
			lift.advance(1.0 / 60)
		assert(lift.done and eye.global_position.is_equal_approx(Vector3(0, 1.65, 5.1)))
		print("floor ", lift.floor_number, " / ", lift.status.text, " / ", eye.global_position)
		room.free()
	quit()
