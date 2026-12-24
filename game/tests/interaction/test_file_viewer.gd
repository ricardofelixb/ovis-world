extends "res://tests/interaction/desktop_case.gd"

const ImageRenderer = preload("res://core/files/image_renderer.gd")
const TextRenderer = preload("res://core/files/text_renderer.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const MARKDOWN := "res://core/files/markdown_renderer.gd"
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
	_take_seat()
	peer.received.emit({"type":"terminal.state", "agent_key":"a", "ready":true, "input_id":"grant", "message":""})
	peer.frames.clear()


func _take_seat() -> void:
	loader.binder.travel(loader.binder.seating.location("a").x)
	controls._goal = controls._people["a"]
	controls.pointer.select(controls._goal)
	controls._arrived()


## Containers place their children at the end of a frame, which a test never reaches.
func _lay_out() -> void:
	for box: Container in controls.viewer.find_children("*", "Container", true, false):
		box.notification(Container.NOTIFICATION_SORT_CHILDREN)


func _done() -> void:
	loader.free()
	settings.free()
	NavigationServer3D.free_rid(_map)
	session.link = _saved[0]
	session.mirror = _saved[1]
	session.reduced_motion = _saved[2]
	root.size = _saved[3]
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":{}, "agents":{}})


func _click_file(path := PATH, line := 0) -> void:
	peer.frames.clear()
	controls.terminal.file_requested.emit(path, line)
	if peer.frames:
		stream = peer.frames[-1].stream_id


func _info(extra := {}, id := stream) -> void:
	peer.receive({"v":1, "type":"file.info", "stream_id":id, "path":"/home/fern/renders/dusk.png", "name":"dusk.png", "size":2048,
		"kind":"image", "mime":"image/png"}.merged(extra, true))


func _chunk(bytes: PackedByteArray, id := stream, seq := 0) -> void:
	var packet := PackedByteArray()
	packet.resize(16)
	packet.encode_u32(0, 1)
	packet.encode_u32(4, id)
	packet.encode_u32(8, seq)
	packet.encode_u32(12, 5)
	packet.append_array(bytes)
	peer.file_chunk.emit(packet)


func _end(error := "", id := stream) -> void:
	peer.receive({"v":1, "type":"file.end", "stream_id":id}.merged({"error":error} if error else {}))


func _settle() -> void:
	for i in 2000:
		controls.viewer._process(0)
		if not _texts().has("Loading…"):
			_lay_out()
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
	check(_says("/home/fern/renders") and _says("2.00 KiB"), "shows the folder and size: %s" % [_texts()])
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
	_lay_out()
	var close: Button = controls.viewer._close
	_mouse(MOUSE_BUTTON_LEFT, close.get_global_rect().get_center())
	check(not controls.viewer.visible and controls.walk.seated, "the close button closes it")
	_done()


func test_leaving_the_app_closes_the_file_and_cancels_its_read() -> void:
	_sit()
	_click_file()
	_info()
	peer.frames.clear()
	controls.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	check(controls.viewer.visible, "an embedded menu taking window focus changes nothing")
	controls.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(not controls.viewer.visible and peer.frames == [{"v":1, "type":"file.close", "stream_id":stream}], "closes and cancels: %s" % [_types()])
	check(controls.walk.seated and controls.terminal._id == "grant", "the seat and grant stay")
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
		controls._cancel()
		_take_seat()
	_done()


func test_a_type_without_a_renderer_shows_its_details_and_is_never_read() -> void:
	_sit()
	for file: Array in [["video", "video/mp4"], ["binary", "application/zip"], ["image", "image/svg+xml"], ["image", "image/gif"]]:
		_click_file("/srv/app/thing.x")
		peer.frames.clear()
		_info({"path":"/srv/app/thing.x", "name":"thing.x", "size":5 * 1024 * 1024 * 1024, "kind":file[0], "mime":file[1]})
		check(not _types().has("file.read"), "%s is not read" % file[1])
		for text: String in ["No preview for this type yet", str(file[1]), "thing.x", "/srv/app", "5.00 GiB", "Sky"]:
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


func _text_view() -> TextRenderer:
	for node in controls.viewer.find_children("*", "Control", true, false):
		if node is TextRenderer and not node.is_queued_for_deletion():
			return node
	return null


func _open_text(file_name: String, text: String, line := 0) -> CodeEdit:
	var path := "/srv/app/" + file_name
	_click_file(path, line)
	_info({"path":path, "name":file_name, "kind":"text", "mime":"text/plain", "size":text.length()})
	_chunk(text.to_utf8_buffer())
	_end()
	_settle()
	peer.frames.clear()
	var view := _text_view()
	return view.find_children("*", "CodeEdit", true, false)[0] if view else null


func _source(count: int) -> String:
	return "\n".join(range(1, count + 1).map(func(n: int) -> String: return "var value_%d := %d" % [n, n]))


func _highlighted(edit: CodeEdit) -> Array:
	return range(edit.get_line_count()).filter(func(i: int) -> bool: return edit.get_line_background_color(i).a > 0)


# The color of the character where `part` starts.
func _color(edit: CodeEdit, line: int, part: String) -> Color:
	var color := edit.get_theme_color("font_readonly_color")
	var regions := edit.syntax_highlighter.get_line_syntax_highlighting(line)
	for column: int in regions:
		if column <= edit.get_line(line).find(part):
			color = regions[column].color
	return color


func test_a_closed_string_ends_its_color() -> void:
	_sit()
	var edit := _open_text("a.gd", "print(\"name\", 42, 'x', 7) # note\nvar total := 1")
	if edit:
		check(_color(edit, 0, "name") == UiTheme.DANGER_BORDER and _color(edit, 0, "x") == UiTheme.DANGER_BORDER, "strings are colored")
		check(_color(edit, 0, "42") == UiTheme.RIM and _color(edit, 0, "7)") == UiTheme.RIM, "a number after a string has its own color")
		check(_color(edit, 0, "# note") == UiTheme.MUTED, "and so has a comment")
		check(_color(edit, 1, "var") == UiTheme.BRASS, "and the next line")
	_key(KEY_ESCAPE)
	edit = _open_text("a.yaml", "owner: Fern's PC\nport: 80")
	if edit:
		check(_color(edit, 1, "80") == UiTheme.RIM, "an apostrophe in plain YAML colors no later line")
	_done()


func test_a_text_file_opens_at_the_line_its_link_names() -> void:
	_sit()
	var source := _source(300)
	var edit := _open_text("sheep.gd", source, 120)
	check(edit and edit.text == source and not edit.editable and edit.gutters_draw_line_numbers, "shows it read only, with numbers")
	if not edit:
		_done()
		return
	edit.adjust_viewport_to_caret() # What the engine does a frame after the text is set.
	var above := 119 - edit.get_first_visible_line()
	var below := edit.get_last_full_visible_line() - 119
	check(above > 5 and absi(above - below) <= 1 and _highlighted(edit) == [119], "line 120 is in the middle and marked: %d %d" % [above, below])
	check(edit.syntax_highlighter is CodeHighlighter and edit.get_theme_font_size("font_size") == controls.viewer._panel.theme.default_font_size,
		"code has colors, at the frame's text size")
	_key(KEY_ESCAPE)
	edit = _open_text("sheep.gd", source, 9999)
	check(edit.get_last_full_visible_line() == 299 and _highlighted(edit) == [299], "a line past the end goes to the last one")
	_key(KEY_ESCAPE)
	edit = _open_text("build.log", "x\n".repeat(30000))
	check(edit.get_first_visible_line() == 0 and _highlighted(edit).is_empty() and not edit.syntax_highlighter, "no line, no colors")
	check(_says("Showing the first 20,000 lines"), "the frame says it is cut: %s" % [_texts()])
	_key(KEY_ESCAPE)
	_open_text("notes.md", "# Title")
	check(not _says("Showing"), "a whole file has no note: %s" % [_texts()])
	_key(KEY_ESCAPE)
	_click_file("/srv/app/core")
	_info({"path":"/srv/app/core", "name":"core", "kind":"text", "mime":"text/plain"})
	_chunk(PackedByteArray([0x7f, 0x45, 0x4c, 0x46, 0]))
	_end()
	_settle()
	check(_says("No preview for this type yet") and not _text_view(), "a NUL byte means it is not text: %s" % [_texts()])
	_done()


func test_keys_scroll_and_copy_a_text_file_and_none_reach_the_agent() -> void:
	_sit()
	var edit := _open_text("sheep.gd", "a".repeat(500) + "\n" + _source(300))
	if not edit:
		check(false, "no text shown")
		_done()
		return
	var page := edit.get_visible_line_count()
	for step: Array in [[KEY_DOWN, 1], [KEY_DOWN, 2], [KEY_UP, 1], [KEY_PAGEDOWN, 1 + page], [KEY_PAGEUP, 1]]:
		var code: Key = step[0]
		var row: int = step[1]
		_key(code)
		_key(code, false)
		check(int(edit.scroll_vertical) == row, "%s scrolls to %d: %d" % [OS.get_keycode_string(code), row, edit.scroll_vertical])
	_key(KEY_END)
	check(edit.get_last_full_visible_line() == 300, "End goes to the last line")
	_key(KEY_HOME)
	check(edit.get_first_visible_line() == 0, "Home goes to the first")
	_key(KEY_RIGHT)
	check(edit.scroll_horizontal > 0, "Right goes along a long line")
	_key(KEY_LEFT)
	check(edit.scroll_horizontal == 0, "and Left back")
	var copied: Array[String] = []
	_text_view().clipboard_set = func(text: String) -> void: copied.append(text)
	_key(KEY_C, true, true)
	check(copied.is_empty(), "nothing selected copies nothing")
	edit.select(1, 4, 2, 5)
	_key(KEY_C, true, true)
	check(copied == ["value_1 := 1\nvar v"], "Ctrl+C copies the selection: %s" % [copied])
	var before := edit.text
	for code: Key in [KEY_A, KEY_X, KEY_V, KEY_Z]:
		_key(code, true, true)
		_key(code)
	for code: Key in [KEY_ENTER, KEY_BACKSPACE, KEY_DELETE, KEY_TAB, KEY_MENU]:
		_key(code)
	check(edit.text == before and not edit.is_menu_visible(), "nothing changes the text")
	check(peer.frames.is_empty() and controls.walk.seated, "nothing reaches the agent: %s" % [_types()])
	_key(KEY_ESCAPE)
	check(not controls.viewer.visible and peer.frames.is_empty() and controls.walk.seated, "Escape closes it")
	_done()


## A point in the text of a row, from the layout: the editor knows character positions only once drawn.
func _at(edit: CodeEdit, row: int, x: float) -> Vector2:
	var margin := edit.get_theme_stylebox("read_only").get_offset()
	return edit.global_position + margin + Vector2(edit.get_total_gutter_width() + x, (row + 0.5) * edit.get_line_height())


func test_the_mouse_scrolls_and_selects_a_text_file() -> void:
	_sit()
	var edit := _open_text("sheep.gd", _source(300))
	if not edit:
		check(false, "no text shown")
		_done()
		return
	var center := edit.get_global_rect().get_center()
	_mouse(MOUSE_BUTTON_WHEEL_DOWN, center)
	var wheeled := edit.scroll_vertical
	check(wheeled > 0, "the wheel scrolls")
	var pan := InputEventPanGesture.new()
	pan.position = center
	pan.delta = Vector2(0, 3)
	root.push_input(pan)
	check(edit.scroll_vertical > wheeled, "and so does a touchpad")
	edit.scroll_vertical = 0
	# Headless Godot has no pointer position, so the Shift+click reaches back to the first character.
	for shift: bool in [false, true]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.position = _at(edit, 2 if shift else 0, 40)
		click.shift_pressed = shift
		for down: bool in [true, false]:
			click.pressed = down
			root.push_input(click)
	var copied: Array[String] = []
	_text_view().clipboard_set = func(text: String) -> void: copied.append(text)
	_key(KEY_C, true, true)
	check(copied == ["var "], "the mouse selects and Ctrl+C copies: %s" % [copied])
	_mouse(MOUSE_BUTTON_RIGHT, center)
	_mouse(MOUSE_BUTTON_MIDDLE, center)
	check(not edit.is_menu_visible() and edit.text == _source(300), "no menu and no paste")
	check(controls.viewer.visible and peer.frames.is_empty(), "nothing reaches the agent: %s" % [_types()])
	_key(KEY_ESCAPE)
	check(not controls.viewer.visible and controls.walk.seated, "Escape still closes after clicking in the text")
	_done()


func _offer(paths: Array) -> void:
	peer.receive({"v":1, "type":"file.end", "stream_id":stream, "error":"ambiguous", "candidates":paths})
	_lay_out()


func _choices() -> Array:
	return controls.viewer._choices


func _choice_texts() -> Array:
	return _choices().map(func(button: Button) -> String: return button.text)


## The paths asked for since the frames were last cleared.
func _opened() -> Array:
	return peer.frames.map(func(frame: Dictionary) -> String: return str(frame.get("path", frame.type)))


func _kept_line() -> int:
	return controls.viewer._line


func test_a_name_several_files_have_lists_them_to_pick_from() -> void:
	_sit()
	var paths := ["/srv/app/src/main.ts", "/srv/web/src/main.ts", "/srv/cli/main.ts"]
	_click_file("main.ts", 12)
	check(peer.frames == [{"v":1, "type":"file.open", "stream_id":stream, "agent_key":"a", "path":"main.ts"}], "the line stays in the game")
	check(_kept_line() == 12, "and the viewer keeps it")
	peer.frames.clear()
	_offer(paths)
	check(_says("Several files have this name") and _choice_texts() == paths,
		"lists every whole path: %s" % [_texts()])
	check(peer.frames.is_empty() and controls.viewer._timeout.is_stopped(), "nothing more is coming")
	for code: Key in [KEY_DOWN, KEY_DOWN, KEY_DOWN, KEY_DOWN, KEY_UP, KEY_DOWN, KEY_A]:
		_key(code)
		_key(code, false)
	var second: Button = _choices()[1]
	check(peer.frames.is_empty() and root.gui_get_focus_owner() == second, "arrows move the choice and nothing reaches the agent")
	_key(KEY_ENTER)
	_key(KEY_ENTER, false)
	check(_opened() == [paths[1]], "Enter opens the chosen one: %s" % [peer.frames])
	check(_kept_line() == 12 and _says("Loading…"), "with its line")
	stream = peer.frames[0].stream_id
	_offer(paths)
	peer.frames.clear()
	_lay_out()
	var last: Button = _choices()[2]
	_mouse(MOUSE_BUTTON_LEFT, last.get_global_rect().get_center())
	check(_opened() == [paths[2]] and _kept_line() == 12, "a click opens one too: %s" % [peer.frames])
	stream = peer.frames[0].stream_id
	_offer(paths)
	peer.frames.clear()
	_key(KEY_ESCAPE)
	_key(KEY_ESCAPE, false)
	check(not controls.viewer.visible and peer.frames.is_empty() and controls.walk.seated, "Escape still closes")
	_click_file("main.ts")
	_key(KEY_ESCAPE)
	_offer(paths)
	check(not controls.viewer.visible, "a late list opens nothing")
	_click_file("main.ts")
	_offer([])
	check(_says("Could not open") and _choices().is_empty(), "an empty list is a failure")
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
	var huge := _picture()
	huge[17] = 0xff # The width now promises millions of pixels.
	_chunk(huge)
	_end()
	_settle()
	check(_says("too large"), "huge dimensions are refused: %s" % [_texts()])
	_done()


## The formatted view's text, or nothing when another view shows.
func _formatted() -> String:
	for node: Node in controls.viewer.find_children("*", "Control", true, false):
		var script: GDScript = node.get_script()
		if script and script.resource_path == MARKDOWN and not node.is_queued_for_deletion():
			return (node.find_children("*", "RichTextLabel", true, false)[0] as RichTextLabel).get_parsed_text()
	return ""


func _press_switch() -> void:
	_lay_out()
	_mouse(MOUSE_BUTTON_LEFT, controls.viewer._switch.get_global_rect().get_center())
	for i in 2000:
		controls.viewer._process(0)
		if controls.viewer._jobs.is_empty():
			break
		OS.delay_msec(1)
	_lay_out()


func _switch_word() -> String:
	var button: Button = controls.viewer._switch
	return button.text if button.is_visible_in_tree() else ""


func test_a_markdown_file_switches_between_formatted_and_text() -> void:
	_sit()
	var source := "# Title\n\n**bold** words\n" + "\nmore\n".repeat(20000)
	_open_text("notes.md", source)
	check(_formatted().begins_with("Title\n") and _formatted().contains("bold words") and not _text_view(), "formatted first")
	check(_switch_word() == "Text" and _says("Showing the first 10,000 lines"), "offers the text, and says how much shows: %s" % [_texts()])
	var facts: String = controls.viewer._facts.text
	_press_switch()
	var text := _text_view()
	check(text and _formatted().is_empty() and _switch_word() == "Formatted", "the button shows the text")
	check(_says("Showing the first 20,000 lines"), "which has the longer limit: %s" % [_texts()])
	if text:
		var edit: CodeEdit = text.find_children("*", "CodeEdit", true, false)[0]
		check(edit.text.begins_with("# Title\n\n**bold**"), "as written")
	_press_switch()
	check(_formatted().contains("bold words") and not _text_view() and _switch_word() == "Text", "and back")
	check(controls.viewer._facts.text == facts, "the note shows once: %s" % controls.viewer._facts.text)
	check(peer.frames.is_empty(), "nothing is asked for again: %s" % [_types()])
	_key(KEY_ESCAPE)
	_click_file()
	check(_switch_word().is_empty(), "no button while loading")
	_key(KEY_ESCAPE)
	_open_text("sheep.gd", "pass")
	check(_text_view() and _switch_word().is_empty(), "one renderer, no button")
	_done()


func test_a_markdown_link_with_a_line_opens_the_text_at_that_line() -> void:
	_sit()
	var edit := _open_text("notes.md", "line\n\n".repeat(100), 40)
	check(edit and _highlighted(edit) == [39] and _switch_word() == "Formatted", "opens the text at line 40")
	_press_switch()
	check(_formatted().begins_with("line"), "the button still formats it")
	_press_switch()
	var view := _text_view()
	var again: CodeEdit = view.find_children("*", "CodeEdit", true, false)[0] if view else null
	check(again and _highlighted(again) == [39], "and back to the line")
	_done()


func test_keys_scroll_and_copy_the_formatted_view_and_none_reach_the_agent() -> void:
	_sit()
	_open_text("notes.md", "first\n\n```\ncode\n```\n" + "\nmore\n".repeat(200))
	var view: Control = controls.viewer._view
	var page: RichTextLabel = view.find_children("*", "RichTextLabel", true, false)[0]
	var bar := page.get_v_scroll_bar()
	var copied: Array[String] = []
	view.set("clipboard_set", func(text: String) -> void: copied.append(text))
	_key(KEY_C, true, true)
	check(copied.is_empty(), "nothing selected copies nothing")
	page.select_all()
	_key(KEY_C, true, true)
	check(copied.size() == 1 and copied[0].contains("first") and copied[0].contains("code"), "Ctrl+C copies the selection: %s" % str(copied).left(80))
	_key(KEY_END)
	var end := bar.value
	check(end > 1000 and is_equal_approx(end, bar.max_value - bar.page), "End goes to the end: %s" % end)
	_key(KEY_HOME)
	check(bar.value == 0, "Home to the start")
	_key(KEY_DOWN)
	var row := bar.value
	_key(KEY_PAGEDOWN)
	check(row > 0 and bar.value > row * 5, "arrows and pages scroll: %s %s" % [row, bar.value])
	for code: Key in [KEY_A, KEY_ENTER, KEY_TAB]:
		_key(code)
	check(peer.frames.is_empty() and controls.walk.seated, "nothing reaches the agent: %s" % [_types()])
	_done()
