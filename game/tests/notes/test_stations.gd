extends "res://tests/interaction/desktop_case.gd"


func test_each_world_has_a_shared_table_and_separate_workspace_notebooks() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var session := root.get_node("Session") as SessionState
	var reduced := session.reduced_motion
	session.reduced_motion = true
	var saved := session.link
	var peer := Peer.new()
	peer.mirror = session.mirror
	peer.state = Peer.State.READY
	peer.host_state = "connected"
	session.link = peer
	var loader := Loader.new()
	root.add_child(loader)
	var card := Card.new()
	card.hide()
	root.add_child(card)
	for world: StringName in [&"meridian", &"costa", &"selva", &"vinter"]:
		loader.switch_to(world)
		controls = Desktop.new()
		loader.world.add_child(controls)
		controls.setup(loader.world, loader.user, card, loader.binder)
		controls.set_physics_process(false)
		for _i in 240:
			controls.advance(1.0 / 60.0)
		var count := 0
		for target in controls.pointer.targets:
			if target.action != "Open notebook":
				continue
			count += 1
			var point := target.bounds.get_center()
			var origin := Vector3(point.x, 1.6, point.z + 2.9)
			if target.room >= 0:
				var board := loader.binder.pr_boards.boards[target.room]
				origin = board.to_global(Vector3(0, 1.6, 1.65))
				check(absf(board.to_local(point).x) > 1.03, "book is clear of the PR face")
			check(controls.pointer.hit(origin, origin.direction_to(point)) == target, "can aim at notebook in " + world)
			controls.pointer.select(target)
			controls.pointer.activate()
			check(controls.notes.visible, "click opens notebook")
			var back := InputEventKey.new()
			back.keycode = KEY_ESCAPE
			back.pressed = true
			root.push_input(back)
		check(count == 4, "three room notebooks and one lounge notebook in " + world)
		controls.free()
	card.free()
	loader.free()
	session.link = saved
	session.reduced_motion = reduced
