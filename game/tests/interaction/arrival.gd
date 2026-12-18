extends SceneTree

const Lift = preload("res://core/arrival/lift.gd")
const Link = preload("res://core/link/link.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for online: bool in [true, false]:
		var link := Link.new()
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
		assert(lift.floor_number == 0)
		link.receive({"v": 1, "type": "welcome", "major": 1, "protocol": "ovis-world-ipc"})
		lift.advance(0.35)
		assert(lift.floor_number == 39)
		if online:
			link.receive({"v": 1, "type": "link.state", "state": "connected"})
			lift.advance(0.4)
			assert(lift.floor_number == 40)
			link.receive({"v": 1, "type": "world.snapshot", "rev": 1, "agents": {}, "machines": {}})
		else:
			link.receive({"v": 1, "type": "world.snapshot", "rev": 0, "agents": {}, "machines": {}})
			link.receive({"v": 1, "type": "link.state", "state": "reconnecting"})
		lift.advance(0.4)
		assert(lift.floor_number == (41 if online else 39))
		if not online:
			assert(lift.status.text == "Ovis unreachable, retrying")
		for tick in 180:
			lift.advance(1.0 / 60)
		assert(lift.done and eye.global_position.is_equal_approx(Vector3(0, 1.65, 5.1)))
		print("floor ", lift.floor_number, " / ", lift.status.text, " / ", eye.global_position)
		room.free()
	quit()
