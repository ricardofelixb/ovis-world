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
		_check_corner_board(loader, world)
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
		if world == &"meridian":
			session.reduced_motion = false
			var lounge := controls._stations[-1].book
			var home := lounge.global_transform
			controls._books[0].activated.emit()
			var motion := controls.notes.motion
			motion._process(0.42)
			check(not lounge.visible and motion._cover.rotation.y < -0.1, "the book leaves its table and opens")
			motion._process(0.3)
			check(controls.notes.page.modulate.a == 1 and not motion.is_processing(), "the book settles on the page")
			controls.notes._close()
			motion._process(0.22)
			check(controls.notes.visible and not lounge.visible, "closing keeps input during return")
			motion._process(0.3)
			check(not controls.notes.visible and lounge.visible and lounge.global_transform == home, "the same book returns to its table")
			session.reduced_motion = true
		controls.free()
	card.free()
	loader.free()
	session.link = saved
	session.reduced_motion = reduced


func _check_corner_board(loader: Loader, world: StringName) -> void:
	var board := loader.binder.pr_boards.boards[0]
	var position := board.global_position
	check(position.x > 14 and position.z > 3 and controls._floor_plan.room_at(position) == 0,
		"board in the far right corner of the first room in " + world)
	var desks := Vector3(7.5, 0, -1.2)
	check(board.global_basis.z.dot(position.direction_to(desks)) > 0.99,
		"board faces inward toward the desks in " + world)
	var map := _navigation_map()
	var approach := controls._pr_board_approach(board)
	var route := NavigationServer3D.map_get_path(map, loader.user.global_position, approach, true)
	check(not route.is_empty() and route[-1].distance_to(approach) < 0.04
		and controls._floor_plan.room_at(approach) == 0,
		"can reach the board without leaving the notebook's room in " + world)
	NavigationServer3D.free_rid(map)
