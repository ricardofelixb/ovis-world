extends "res://tests/case.gd"

const Board = preload("res://core/presentation/operations_board.gd")


func _visible_text(board: Board) -> PackedStringArray:
	var text := PackedStringArray()
	for label: Label3D in board.find_children("*", "Label3D", true, false):
		if label.is_visible_in_tree():
			text.append(label.text)
	return text


func _press(view: Viewport, code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	view.push_input(event)


func _click(camera: Camera3D, point: Vector3) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = camera.unproject_position(point)
	click.pressed = true
	camera.get_viewport().push_input(click, true)


func test_directory_inputs_only_turn_pages() -> void:
	var view := (Engine.get_main_loop() as SceneTree).root
	var board := Board.new()
	view.add_child(board)
	var camera := Camera3D.new()
	camera.position.z = 2
	view.add_child(camera)
	camera.make_current()
	var calls: Array[String] = []
	var flips: Array[int] = []
	board.called.connect(func(key: String) -> void: calls.append(key))
	board.flipped.connect(func() -> void: flips.append(1))
	var rows := {}
	var places := {}
	for i in 27:
		var key := "crew%02d" % i
		rows[key] = {"label":key, "attention":"idle"}
		places[key] = Vector2i(1 + floori(i / 12.0), 1 + i % 12)
	board.set_directory(places)
	board.update(rows, {}, 0, 0, false, 0)
	check(not "CALL" in " ".join(_visible_text(board)), "no call prompt")
	for page in 7:
		var text := _visible_text(board)
		for i in 27:
			check(("CREW%02d" % i in text) == (floori(i / 4.0) == page), "each agent appears once")
		board.activate()
	check("CREW00" in _visible_text(board), "activation wraps after a partial page")
	board.move(-1)
	check("CREW26" in _visible_text(board), "desktop reverse traversal wraps")
	for code: Key in [KEY_ENTER, KEY_KP_ENTER, KEY_DOWN, KEY_PAGEDOWN, KEY_UP, KEY_PAGEUP]:
		var before := _visible_text(board)
		_press(view, code)
		check(before != _visible_text(board), "browse with %s" % OS.get_keycode_string(code))
	check("CREW04" in _visible_text(board), "keyboard advances and reverses by page")
	_click(camera, Vector3(0, 0.05, 0))
	check("CREW08" in _visible_text(board), "row click advances")
	_click(camera, Vector3(0.45, 0.44, 0))
	check("CREW04" in _visible_text(board), "previous page button")
	_click(camera, Vector3(0.91, 0.44, 0))
	check("CREW08" in _visible_text(board), "next page button")
	board.accepts_input = func(_event: InputEvent) -> bool: return false
	_click(camera, Vector3.ZERO)
	_press(view, KEY_ENTER)
	check("CREW08" in _visible_text(board), "respect desktop input ownership")
	board.set_directory({})
	board.update({"solo":rows.crew00}, {}, 0, 0, false, 0)
	board.activate()
	check("CREW00" in _visible_text(board), "an empty location map stays informational")
	board.update({}, {}, 0, 0, false, 0)
	board.activate()
	check(not board.visible and calls.is_empty(), "no input ever calls an agent")
	check(flips.is_empty(), "turning pages is silent")
	camera.free()
	board.free()
