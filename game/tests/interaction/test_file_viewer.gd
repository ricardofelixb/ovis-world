extends "res://tests/interaction/desktop_case.gd"

const ImageRenderer = preload("res://core/files/image_renderer.gd")
const PATH := "~/renders/dusk.png"

var tree := Engine.get_main_loop() as SceneTree
var root := tree.root
var session := root.get_node("Session") as SessionState
var peer := Peer.new()
var loader := Loader.new()
var settings := Card.new()
var stream := 0
var _saved := [session.link, session.mirror, session.reduced_motion, root.size]
var _map: RID


func _agent(key: String, machine: String) -> Dictionary:
	return {"key":key, "label":key, "machineId":machine, "workspaceId":machine, "workspaceLabel":machine,
		"paneId":key, "terminalId":key, "agentKind":"pi", "freshness":"live", "attention":"idle", "capabilities":{"dictate":true}}


func _roster(agents: Dictionary) -> void:
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "agents":agents, "machines":{
		"local":{"name":"Meadow", "state":"connected", "freshness":"live", "drive":true},
		"sky":{"name":"Sky", "state":"connected", "freshness":"live", "drive":true}}})


## Seated at an agent on another PC, with a live input grant.
func _sit() -> void:
	root.size = Vector2i(1280, 720)
	peer.mirror = session.mirror
	peer.state = Peer.State.READY
	peer.host_state = "connected"
	session.link = peer
	session.reduced_motion = true
	root.add_child(loader)
	settings.hide()
	root.add_child(settings)
	loader.switch_to(&"meridian")
	loader.binder.seating.configure("")
	_roster({"a":_agent("a", "sky"), "b":_agent("b", "local")})
	controls = Desktop.new()
	loader.world.add_child(controls)
	controls.setup(loader.world, loader.user, settings, loader.binder)
	controls.set_physics_process(false)
	controls.terminal.mic.stream = null
	for tick in 240:
		controls.advance(1.0 / 60)
	_map = _navigation_map()
	loader.binder.travel(loader.binder.seating.location("a").x)
	controls._goal = controls._people["a"]
	controls.pointer.select(controls._goal)
	controls._arrived()
	peer.received.emit({"type":"terminal.state", "agent_key":"a", "ready":true, "input_id":"grant", "message":""})
	peer.frames.clear()


func _done() -> void:
	loader.free()
	settings.free()
	NavigationServer3D.free_rid(_map)
	session.link = _saved[0]
	session.mirror = _saved[1]
	session.reduced_motion = _saved[2]
	root.size = _saved[3]
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":{}, "agents":{}})


func _click_file(path := PATH) -> void:
	peer.frames.clear()
	controls.terminal.file_requested.emit(path)
	if peer.frames:
		stream = peer.frames[-1].stream_id


func _info(extra := {}, id := stream) -> void:
	peer.receive({"v":1, "type":"file.info", "stream_id":id, "path":"/home/fern/renders/dusk.png", "name":"dusk.png", "size":2048,
		"kind":"image", "mime":"image/png"}.merged(extra, true))


func _chunk(bytes: PackedByteArray, id := stream, seq := 0) -> void:
	var packet := PackedByteArray()
	packet.resize(16)
	for i in 4:
		packet.encode_u32(i * 4, [1, id, seq, 5][i])
	packet.append_array(bytes)
	peer.file_chunk.emit(packet)


func _end(error := "", id := stream) -> void:
	peer.receive({"v":1, "type":"file.end", "stream_id":id}.merged({"error":error} if error else {}))


func _settle() -> void:
	for i in 2000:
		controls.viewer._process(0)
		if not _texts().has("Loading…"):
			return
		OS.delay_msec(1)


func _picture(width := 40, height := 20) -> PackedByteArray:
	return Image.create_empty(width, height, false, Image.FORMAT_RGB8).save_png_to_buffer()


func _shown() -> ImageRenderer:
	for node in controls.viewer.find_children("*", "Control", true, false):
		if node is ImageRenderer and not node.is_queued_for_deletion():
			return node
	return null


func _texts() -> Array[String]:
	var out: Array[String] = []
	for label: Label in controls.viewer.find_children("*", "Label", true, false):
		if label.is_visible_in_tree() and label.text:
			out.append(label.text)
	return out


func _says(text: String) -> bool:
	return " | ".join(_texts()).contains(text)


func _key(code: Key, down := true, ctrl := false, shift := false) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	key.pressed = down
	key.ctrl_pressed = ctrl
	key.shift_pressed = shift
	key.unicode = code if code >= KEY_A and code <= KEY_Z and not ctrl else 0
	root.push_input(key)


func _mouse(button: MouseButton, at: Vector2) -> void:
	for down: bool in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = button
		click.pressed = down
		click.position = at
		click.global_position = at
		root.push_input(click)


func _types() -> Array:
	return peer.frames.map(func(frame: Dictionary) -> String: return frame.type)


func test_a_clicked_file_loads_and_shows_at_its_real_size_at_most() -> void:
	_sit()
	controls.terminal.seated_panel._cursor_is_hand = true
	_click_file()
	check(peer.frames == [{"v":1, "type":"file.open", "stream_id":stream, "agent_key":"a", "path":PATH}], "asks for the path and agent only")
	check(controls.viewer.visible and _says("Loading…") and _says("dusk.png") and _says("~/renders") and _says("Sky"), "names what loads: %s" % [_texts()])
	check(not controls.terminal.seated_panel._cursor_is_hand, "the link's hand cursor goes")
	_info()
	check(peer.frames[-1] == {"v":1, "type":"file.read", "stream_id":stream}, "a type it can show is read")
	check(_says("/home/fern/renders") and _says("2 KiB"), "shows the folder and size: %s" % [_texts()])
	var bytes := _picture()
	_chunk(bytes.slice(0, 30))
	_chunk(bytes.slice(30), stream, 1)
	_end()
	_settle()
	var small := _shown()
	check(small and small.picture_rect().size == Vector2(40, 20), "a small picture keeps its size")
	peer.frames.clear()
	_key(KEY_ESCAPE)
	check(not controls.viewer.visible and peer.frames.is_empty(), "a complete file needs no cancelling")
	_click_file()
	_info()
	_chunk(_picture(4000, 1000))
	_end()
	_settle()
	var big := _shown()
	check(big and big != small and is_equal_approx(big.picture_rect().size.aspect(), 4.0) and big.picture_rect().size.x <= big.size.x
		and big.picture_rect().size.x > 900, "a big one fits the frame")
	_done()


func test_escape_closes_the_viewer_and_no_input_reaches_the_agent_until_then() -> void:
	_sit()
	controls.terminal.clipboard_get = func() -> String: return "pasted"
	_click_file()
	peer.frames.clear()
	var center := Vector2(root.size) / 2
	for code: Key in [KEY_A, KEY_ENTER, KEY_TAB, KEY_F11, KEY_F10, KEY_PAGEUP, KEY_UP]:
		_key(code)
		_key(code, false)
	_key(KEY_V, true, true, true)
	_key(KEY_V, true, true)
	_key(KEY_C, true, true)
	_key(KEY_SPACE, true, true, true)
	_key(KEY_TAB, true, true)
	_mouse(MOUSE_BUTTON_WHEEL_UP, center)
	_mouse(MOUSE_BUTTON_LEFT, center)
	_mouse(MOUSE_BUTTON_RIGHT, Vector2(4, 4))
	check(controls.viewer.visible and peer.frames.is_empty() and not controls.terminal.mic.recording, "nothing gets past it: %s" % [_types()])
	check(not settings.visible and not controls.terminal.screen.visible and controls.walk.seated, "nothing else opens or moves")
	_key(KEY_ESCAPE)
	_key(KEY_ESCAPE, false)
	check(not controls.viewer.visible and peer.frames == [{"v":1, "type":"file.close", "stream_id":stream}], "Escape only closes it and cancels the read")
	check(controls.walk.seated and session.focused_agent_key == "a" and controls.terminal._id == "grant", "the terminal kept its focus and grant")
	peer.frames.clear()
	_key(KEY_A)
	_key(KEY_ESCAPE)
	check(peer.frames.size() == 2 and str(peer.frames[0].text) == "A" and str(peer.frames[1].key) == "Escape"
		and str(peer.frames[1].input_id) == "grant", "keys and Escape go to the agent again")
	_click_file()
	_mouse(MOUSE_BUTTON_LEFT, Vector2(4, 4))
	check(not controls.viewer.visible and controls.walk.seated, "a click outside closes only the viewer")
	_click_file()
	var close: Button = controls.viewer.find_children("*", "Button", true, false)[0]
	_mouse(MOUSE_BUTTON_LEFT, close.get_global_rect().get_center())
	check(not controls.viewer.visible and controls.walk.seated, "the close button closes it")
	_done()


func test_late_replies_are_dropped() -> void:
	_sit()
	_click_file()
	var old := stream
	_key(KEY_ESCAPE)
	_info({}, old)
	check(not controls.viewer.visible, "a reply after closing opens nothing")
	_click_file("/tmp/other.png")
	peer.frames.clear()
	_info({}, old)
	_chunk(_picture(), old)
	_end("not_found", old)
	check(peer.frames.is_empty() and _says("Loading…") and _says("other.png"), "a reply for another file changes nothing")
	_info()
	_chunk(_picture())
	_end()
	_key(KEY_ESCAPE)
	_click_file()
	for i in 200:
		controls.viewer._process(0)
		OS.delay_msec(1)
	check(not _shown() and _says("Loading…"), "a decode that outlives its file is not shown")
	for change: String in ["agent", "gone", "floor", "desk", "host", "link"]:
		if not controls.viewer.visible:
			_click_file()
		check(controls.viewer.visible, "open before the %s changes" % change)
		match change:
			"agent":
				var next := _agent("a", "sky")
				next.terminalId = "new"
				_roster({"a":next, "b":_agent("b", "local")})
			"gone": _roster({"b":_agent("b", "local")})
			"floor": loader.binder.travel(loader.binder.current_floor % loader.binder.floors.size() + 1)
			"desk": session.depart()
			"host": peer.receive({"v":1, "type":"link.state", "state":"reconnecting"})
			"link": peer.state = Peer.State.RECONNECTING
		check(not controls.viewer.visible, "closes when the %s changes" % change)
		_info()
		check(not controls.viewer.visible, "and stays closed")
		peer.state = Peer.State.READY
		peer.host_state = "connected"
		_roster({"a":_agent("a", "sky"), "b":_agent("b", "local")})
		loader.binder.travel(loader.binder.seating.location("a").x)
		session.focus("a")
	_done()


func test_a_type_without_a_renderer_shows_its_details_and_is_never_read() -> void:
	_sit()
	for file: Array in [["text", "text/x-python"], ["binary", "application/zip"], ["image", "image/svg+xml"], ["image", "image/gif"]]:
		_click_file("/srv/app/thing.x")
		peer.frames.clear()
		_info({"path":"/srv/app/thing.x", "name":"thing.x", "size":5 * 1024 * 1024 * 1024, "kind":file[0], "mime":file[1]})
		check(not _types().has("file.read"), "%s is not read" % file[1])
		for text: String in ["No preview for this type yet", str(file[1]), "thing.x", "/srv/app", "5 GiB", "Sky"]:
			check(_says(text), "%s says %s: %s" % [file[1], text, _texts()])
		_key(KEY_ESCAPE)
	# The name promised a type the bytes don't have.
	_click_file()
	_info()
	_chunk("GIF89a and more".to_ascii_buffer())
	_end()
	_settle()
	check(_says("No preview for this type yet"), "bytes decide the type: %s" % [_texts()])
	_done()


func test_failures_give_a_plain_reason() -> void:
	_sit()
	for failure: Array in [["not_found", "File not found"], ["denied", "Access refused"], ["too_large", "too large"], ["offline", "Sky is offline"],
			["timeout", "took too long"], ["failed", "Could not open"], ["something new", "Could not open"]]:
		_click_file()
		_end(str(failure[0]))
		check(_says(str(failure[1])) and _says("dusk.png") and not _says("Loading…"), "%s: %s" % [failure[0], _texts()])
		peer.frames.clear()
		_key(KEY_ESCAPE)
		check(not controls.viewer.visible and peer.frames.is_empty(), "closes without cancelling what already ended")
	_click_file()
	controls.viewer._timeout.timeout.emit()
	check(_says("took too long") and _types() == ["file.open", "file.close"], "a silent companion times out")
	_key(KEY_ESCAPE)
	_click_file()
	_info()
	_chunk(_picture(), stream, 1)
	check(_says("Could not open"), "a missing part fails the file")
	_key(KEY_ESCAPE)
	_click_file()
	_info()
	_chunk(_huge(60000, 60000))
	_end()
	_settle()
	check(_says("too large"), "huge dimensions are refused: %s" % [_texts()])
	_done()


## A PNG header that promises these dimensions, with nothing behind it.
func _huge(width: int, height: int) -> PackedByteArray:
	var png := _picture()
	for i in 4:
		png[16 + i] = width >> (24 - 8 * i) & 0xff
		png[20 + i] = height >> (24 - 8 * i) & 0xff
	return png


func test_image_dimensions_come_from_the_bytes_before_decoding() -> void:
	var image := Image.create_empty(300, 170, false, Image.FORMAT_RGB8)
	var clear := Image.create_empty(300, 170, false, Image.FORMAT_RGBA8)
	for bytes: PackedByteArray in [image.save_png_to_buffer(), image.save_jpg_to_buffer(), image.save_webp_to_buffer(),
			image.save_webp_to_buffer(true), clear.save_webp_to_buffer(), clear.save_webp_to_buffer(true)]:
		check(ImageRenderer.measure(bytes) == Vector2i(300, 170), "measures %s" % bytes.slice(0, 16).hex_encode())
		var decoded: Image = ImageRenderer.decode(bytes).get("content")
		check(decoded and decoded.get_size() == Vector2i(300, 170), "decodes it")
		# No cut may read past the end or count as a picture.
		for size: int in [0, 1, 3, 11, 12, 16, 20, 24]:
			check(ImageRenderer.measure(bytes.slice(0, size)) == Vector2i.ZERO, "a header cut at %d has no size" % size)
	# The extended WebP header holds its own canvas size, and may announce frames.
	var extended := "RIFF".to_ascii_buffer() + "00000000".hex_decode() + "WEBPVP8X".to_ascii_buffer() + "0a00000000000000ffff00ffff00".hex_decode()
	check(ImageRenderer.measure(extended) == Vector2i(65536, 65536), "reads the canvas size")
	check(ImageRenderer.decode(extended) == {"error":"too_large"}, "and refuses it")
	extended[20] = 2
	check(ImageRenderer.decode(extended) == {"error":"unsupported"}, "an animation has no preview yet")
	for size: Vector2i in [Vector2i(60000, 60000), Vector2i(20000, 1), Vector2i(8000, 8000)]:
		check(ImageRenderer.decode(_huge(size.x, size.y)) == {"error":"too_large"}, "refuses %s" % size)
	check(ImageRenderer.decode(_huge(0, 5)) == {"error":"failed"}, "refuses an empty picture")
	for other: String in ["", "GIF89a", "<svg xmlns=", "RIFF1234WAVEfmt ", "plain text that is long enough"]:
		check(ImageRenderer.decode(other.to_ascii_buffer()) == {"error":"unsupported"}, "not a picture: " + other)
