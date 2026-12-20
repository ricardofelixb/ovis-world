extends "res://tests/case.gd"

const View = preload("res://core/terminal/terminal_view.gd")
const Fullscreen = preload("res://core/terminal/fullscreen.gd")
const SeatedPanel = preload("res://core/terminal/seated_panel.gd")
const Desk = preload("res://core/terminal/desk_input.gd")
const SessionState = preload("res://core/session.gd")

class Peer extends "res://core/link/link.gd":
	var frames: Array[Dictionary] = []
	func image_paste(id: int, png: PackedByteArray) -> void:
		frames.append({"type":"image.paste", "id":id, "png":png})
	func clip(_id: int, _wav: PackedByteArray) -> void:
		pass
	func send(frame: Dictionary) -> void:
		frames.append(frame)

var holder: Node3D
var peer: Peer
var session: SessionState
var desk: Desk
var clipboard := ""
var copied: Array[String] = []
var row := {"machineId":"m", "terminalId":"t", "paneId":"p", "agentKind":"pi", "freshness":"live",
	"target":{"binding":"one"}, "capabilities":{"send":true, "dictate":true, "speak":true}}


# Each row is a list of runs; a run with a sixth element is a single wide cell.
func _grid(view: View, rows: Array, cols := 40, height := 10, seq := 1, links := [], cursor_y := -1) -> void:
	var runs := []
	runs.resize(height)
	runs.fill([])
	var row_links := []
	row_links.resize(height)
	row_links.fill([])
	for y in rows.size():
		runs[y] = rows[y]
	for link: Array in links:
		row_links[link[0]] = [link.slice(1)]
	view.receive({"type":"desk.terminal.grid", "seq":seq, "cols":cols, "rows":height, "runs":runs,
		"links":row_links, "cursor":{"visible":cursor_y >= 0, "x":0, "y":maxi(cursor_y, 0)}})


func _view() -> View:
	holder = Node3D.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(holder)
	var view := View.new()
	holder.add_child(view)
	return view


func _screen(view: View) -> Fullscreen:
	var screen := Fullscreen.new()
	holder.add_child(screen)
	screen.setup(view, 18)
	screen.set_anchors_preset(Control.PRESET_TOP_LEFT)
	screen.size = Vector2(1920, 1080)
	screen.toggle()
	return screen


func _panel(view: View) -> SeatedPanel:
	var panel := SeatedPanel.new()
	holder.add_child(panel)
	panel.setup(view, 18)
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = Vector2(1920, 1080)
	panel.open_from_monitor(true)
	panel.advance(0.2)
	return panel


func _area(surface: Fullscreen) -> Rect2:
	if surface is SeatedPanel:
		return (surface as SeatedPanel)._inner_rect((surface as SeatedPanel).target_rect())
	return Rect2(Vector2.ZERO, surface.size - Vector2(0, surface._footer))


func _point(surface: Fullscreen, cell: Vector2i) -> Vector2:
	var cells := Fullscreen.crop_cells(surface._view, surface._overlay, surface.cell_width, _area(surface))
	var local := Array(Fullscreen.crop_rows(surface._view, surface._overlay)).find(cell.y)
	check(local >= 0, "row %d is visible" % cell.y)
	return cells.position + Vector2(cell.x - surface.window.position.x + 0.5, local + 0.5) * cells.size


func _press(at: Vector2, down := true) -> InputEventMouseButton:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = down
	click.position = at
	return click


func _motion(at: Vector2) -> InputEventMouseMotion:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	return motion


# Send a press, a drag and a release through `handle`, which may be a surface or the desk.
func _drag(handle: Callable, from: Vector2, to: Vector2) -> void:
	handle.call(_press(from))
	handle.call(_motion(from.lerp(to, 0.5)))
	handle.call(_motion(to))
	handle.call(_press(to, false))


func _select(surface: Fullscreen, from: Vector2i, to: Vector2i) -> String:
	_drag(surface.handle, _point(surface, from), _point(surface, to))
	return surface.selected_text()


func test_drag_selects_forward_and_backward_with_trimmed_lines() -> void:
	var view := _view()
	_grid(view, [[], [], [[0, "hello world   "]], [[0, "second line"]], [[0, "third"]]])
	var screen := _screen(view)
	check(not screen.has_selection() and screen.selected_text() == "", "starts without a selection")
	check(_select(screen, Vector2i(2, 2), Vector2i(6, 2)) == "llo w", "forward drag on one line")
	check(_select(screen, Vector2i(6, 2), Vector2i(2, 2)) == "llo w", "backward drag on one line")
	var forward := _select(screen, Vector2i(6, 2), Vector2i(4, 4))
	check(forward == "world\nsecond line\nthird", "multi-line drag trims and joins lines: %s" % forward.c_escape())
	check(_select(screen, Vector2i(4, 4), Vector2i(6, 2)) == forward, "backward multi-line drag matches")
	check(_select(screen, Vector2i(14, 3), Vector2i(30, 3)) == "", "blank cells copy nothing")
	_select(screen, Vector2i(6, 2), Vector2i(4, 4))
	var rects := Fullscreen.selection_rects(view, screen._overlay, screen.cell_width, _area(screen),
		Vector2i(4, 4), Vector2i(6, 2))
	var cells := Fullscreen.crop_cells(view, screen._overlay, screen.cell_width, _area(screen))
	check(rects.size() == 3, "one highlight per selected row: %d" % rects.size())
	check(rects[0].position.is_equal_approx(cells.position + Vector2(6 - screen.window.position.x, 2 - screen.window.position.y) * cells.size)
		and is_equal_approx(rects[2].size.x, 5 * cells.size.x), "highlight covers the selected cells")
	screen.clear_selection()
	check(not screen.has_selection() and screen.selected_text() == "", "clear_selection drops the selection")
	_select(screen, Vector2i(2, 2), Vector2i(6, 2))
	var at := _point(screen, Vector2i(3, 3))
	screen.handle(_press(at))
	screen.handle(_press(at, false))
	check(not screen.has_selection(), "a plain click clears the selection")
	holder.free()


func test_wide_characters_are_copied_whole() -> void:
	var view := _view()
	_grid(view, [[[0, "a"], [1, "雪", null, null, 0, 2], [3, "b"]]])
	var screen := _screen(view)
	check(_select(screen, Vector2i(2, 0), Vector2i(3, 0)) == "雪b", "a drag from the right half takes the whole glyph")
	check(_select(screen, Vector2i(0, 0), Vector2i(1, 0)) == "a雪", "a drag to the left half takes the whole glyph")
	var rects := Fullscreen.selection_rects(view, screen._overlay, screen.cell_width, _area(screen),
		Vector2i(0, 0), Vector2i(1, 0))
	var cells := Fullscreen.crop_cells(view, screen._overlay, screen.cell_width, _area(screen))
	check(rects.size() == 1 and is_equal_approx(rects[0].size.x, 3 * cells.size.x), "highlight covers both halves")
	holder.free()


func test_detached_footer_rows_select_and_highlight() -> void:
	var view := _view()
	var rows := []
	rows.resize(76)
	rows.fill([])
	rows[25] = [[0, "body"]]
	rows[70] = [[0, "status"]]
	rows[75] = [[0, "tail of the prompt"]]
	_grid(view, rows, 94, 76, 1, [], 73)
	var screen := _screen(view)
	check(screen.footer_rows > 0, "the screen detaches a footer: %d" % screen.footer_rows)
	check(_select(screen, Vector2i(0, 75), Vector2i(3, 75)) == "tail", "select within a footer row")
	var rects := Fullscreen.selection_rects(view, screen._overlay, screen.cell_width, _area(screen),
		Vector2i(0, 75), Vector2i(3, 75))
	var cells := Fullscreen.crop_cells(view, screen._overlay, screen.cell_width, _area(screen))
	check(rects.size() == 1 and is_equal_approx(rects[0].position.y, cells.position.y + (screen.window.size.y - 1) * cells.size.y),
		"footer highlight sits on the last window row")
	check(_select(screen, Vector2i(3, 75), Vector2i(0, 70)) == "status\n\n\n\n\ntail", "backward drag across footer rows")
	holder.free()


func test_drag_over_link_selects_without_opening_and_click_still_opens() -> void:
	_seat()
	_grant()
	_grid(session.terminal_view, [[[0, "see https://a.example now"]]], 40, 10, 2, [[0, 4, 21, "https://a.example"]])
	var panel := desk.seated_panel
	panel.advance(SeatedPanel.RESIZE_HOLD_SECONDS)
	var opened: Array[String] = []
	panel.open_url = func(url: String) -> void: opened.append(url)
	check(_select(panel, Vector2i(6, 0), Vector2i(24, 0)) == "tps://a.example now", "drag from a link selects text")
	check(opened.is_empty() and copied == ["tps://a.example now"], "a drag copies instead of opening the link")
	copied.clear()
	var link := _point(panel, Vector2i(8, 0))
	check(panel.handle(_press(link)) and opened.is_empty(), "press on a link waits for release")
	check(panel.handle(_press(link, false)) and opened == ["https://a.example"], "click on a link opens it")
	check(not panel.has_selection() and copied.is_empty(), "click on a link clears the selection without copying")
	_select(panel, Vector2i(0, 0), Vector2i(2, 0))
	panel.dismiss_enabled = true
	var dismissed: Array[int] = [0]
	panel.dismiss_requested.connect(func() -> void: dismissed[0] += 1)
	check(panel.handle(_press(panel.dismiss_rect().get_center())) and dismissed[0] == 1, "dismiss button still works")
	session.free()


func test_selection_clears_when_the_view_changes_or_closes() -> void:
	var view := _view()
	_grid(view, [[[0, "hello"]]])
	var screen := _screen(view)
	_select(screen, Vector2i(0, 0), Vector2i(4, 0))
	_grid(view, [[[0, "hello"]]], 40, 10, 2)
	check(screen.selected_text() == "hello", "a same-size frame keeps the selection")
	_grid(view, [[[0, "hello"]]], 50, 10, 3)
	check(not screen.has_selection(), "grid resize clears the selection")
	_select(screen, Vector2i(0, 0), Vector2i(4, 0))
	view.clear()
	check(not screen.has_selection(), "cleared view clears the selection")
	_grid(view, [[[0, "hello"]]], 50, 10, 4)
	_select(screen, Vector2i(0, 0), Vector2i(4, 0))
	screen.toggle()
	screen.toggle()
	check(not screen.has_selection(), "toggle clears the selection")
	_select(screen, Vector2i(0, 0), Vector2i(4, 0))
	screen.close()
	check(not screen.has_selection(), "close clears the selection")

	var panel := _panel(view)
	_select(panel, Vector2i(0, 0), Vector2i(4, 0))
	check(panel.selected_text() == "hello", "panel selects")
	panel.clear_hover()
	check(not panel.has_selection(), "leaving the desk clears the selection")
	_select(panel, Vector2i(0, 0), Vector2i(4, 0))
	panel.fold_to_monitor(true)
	check(not panel.has_selection(), "fold clears the selection")
	holder.free()


func _seat() -> void:
	peer = Peer.new()
	session = SessionState.new()
	desk = Desk.new()
	desk.clipboard_get = func() -> String: return clipboard
	desk.clipboard_set = func(text: String) -> void: copied.append(text)
	desk.clipboard_has_image = func() -> bool: return false
	desk.clipboard_get_image = func() -> Image: return null
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.add_child(session)
	session.link = peer
	peer.state = Peer.State.READY
	session.mirror.apply({"type":"world.snapshot", "rev":1, "agents":{"a":row}, "machines":{"m":{"drive":true}}})
	session.add_child(desk)
	desk.setup(session)
	desk.mic.stream = null
	session.focus("a")
	_grid(session.terminal_view, [[[0, "hello world"]], [[0, "second"]]])
	desk.open_seated(true)
	desk.seated_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	desk.seated_panel.size = Vector2(1920, 1080)
	desk.seated_panel.advance(0.2)
	desk.begin()


func _grant() -> void:
	peer.received.emit({"type":"terminal.state", "agent_key":"a", "input_id":"token", "ready":true, "message":""})
	peer.frames.clear()


func _chord(code: Key, echo := false, shift := true) -> void:
	for down: bool in [true, false]:
		var event := InputEventKey.new()
		event.pressed = down
		event.keycode = code
		event.physical_keycode = code
		if code == KEY_V and not shift:
			event.command_or_control_autoremap = true
		else:
			event.ctrl_pressed = true
		event.shift_pressed = shift
		desk.handle(event)
		if down and echo:
			event.echo = true
			desk.handle(event)


func _keys() -> Array:
	return peer.frames.filter(func(frame: Dictionary) -> bool: return frame.type == "terminal.key")


func test_drag_copies_on_release_and_ctrl_shift_c_copies_again() -> void:
	_seat()
	_grant()
	var panel := desk.seated_panel
	var start := _point(panel, Vector2i(5, 0))
	var end := _point(panel, Vector2i(2, 1))
	desk.handle(_press(start))
	desk.handle(_motion(start.lerp(end, 0.5)))
	desk.handle(_motion(end))
	check(panel.has_selection() and copied.is_empty(), "drag highlights without copying")
	desk.handle(_press(end, false))
	check(copied == [" world\nsec"] and not desk.notice.visible, "release silently copies once, preserving whitespace")
	check(panel.selected_text() == " world\nsec", "the seated selection stays highlighted")
	copied.clear()
	_chord(KEY_C)
	check(copied == [" world\nsec"] and desk.notice.text == "Copied", "Ctrl+Shift+C copies the selection")
	check(_keys().is_empty(), "Ctrl+Shift+C with a selection sends nothing")
	panel.clear_selection()
	_chord(KEY_C, true)
	check(copied.size() == 1 and _keys().is_empty(), "Ctrl+Shift+C without a selection never becomes Ctrl+C")

	var f11 := InputEventKey.new()
	f11.pressed = true
	f11.keycode = KEY_F11
	desk.handle(f11)
	desk.screen.set_anchors_preset(Control.PRESET_TOP_LEFT)
	desk.screen.size = Vector2(1920, 1080)
	check(desk.screen.visible, "fullscreen opens")
	copied.clear()
	_drag(desk.handle, _point(desk.screen, Vector2i(0, 1)), _point(desk.screen, Vector2i(5, 1)))
	check(copied == ["second"] and desk.screen.has_selection(), "fullscreen release copies once and keeps the highlight")
	_chord(KEY_C)
	check(copied == ["second", "second"] and _keys().is_empty(), "fullscreen Ctrl+Shift+C copies again")
	_chord(KEY_C, false, false)
	var interrupt: bool = _keys().size() == 1 and _keys()[0].ctrl and _keys()[0].key == "c"
	check(interrupt and not desk.screen.has_selection(), "plain Ctrl+C still interrupts and clears the selection")
	session.free()


func test_click_blank_rows_and_cancelled_drag_leave_clipboard_alone() -> void:
	_seat()
	_grant()
	var panel := desk.seated_panel
	var start := _point(panel, Vector2i.ZERO)
	var end := _point(panel, Vector2i(8, 0))
	desk.handle(_press(start))
	desk.handle(_press(start, false))
	check(copied.is_empty(), "a plain click does not copy")
	_drag(desk.handle, _point(panel, Vector2i(0, 2)), _point(panel, Vector2i(3, 4)))
	check(panel.selected_text() == "\n\n" and copied.is_empty() and not desk.notice.visible, "blank rows copy nothing")
	desk.handle(_press(start))
	desk.handle(_motion(end))
	var cancel := _press(end, false)
	cancel.canceled = true
	desk.handle(cancel)
	check(copied.is_empty(), "a cancelled drag does not copy")
	desk.handle(_press(start))
	desk.handle(_motion(end))
	desk.clear_input()
	desk.handle(_press(end, false))
	check(copied.is_empty(), "a late release after clearing input does not copy")
	session.free()


func test_image_paste_shortcuts_and_results() -> void:
	_seat()
	var image := Image.create_empty(2, 1, false, Image.FORMAT_RGB8)
	desk.clipboard_has_image = func() -> bool: return true
	desk.clipboard_get_image = func() -> Image: return image
	_chord(KEY_V)
	check(desk.notice.text == "Paste not sent", "an image needs a grant")
	_grant()
	var starts := []
	desk.input_started.connect(func() -> void: starts.append(true))
	_select(desk.seated_panel, Vector2i.ZERO, Vector2i(3, 0))
	_chord(KEY_V)
	check(not desk.seated_panel.has_selection() and starts.size() == 1, "image clears selection and stops speech")
	var id: int = peer.frames[0].clip_id
	check(peer.frames == [{"type":"image.begin", "v":1, "agent_key":"a", "input_id":"token", "clip_id":id},
		{"type":"image.paste", "id":id, "png":image.save_png_to_buffer()}], "begin then PNG on the seated grant")
	peer.received.emit({"type":"image.end", "clip_id":id + 1, "error":"stale"})
	_chord(KEY_V, false, false)
	var enter := InputEventKey.new()
	enter.pressed = true
	enter.keycode = KEY_ENTER
	desk.handle(enter)
	check(peer.frames.size() == 2 and desk.notice.text == "Uploading image...", "no second upload or racing Enter")
	peer.received.emit({"type":"image.end", "clip_id":id, "error":""})
	check(desk.notice.text == "Image pasted", "matched insertion confirmed")
	desk.screen.toggle()
	peer.frames.clear()
	_chord(KEY_V, false, false)
	var next: int = peer.frames[0].clip_id
	check(next > id and peer.frames.size() == 2 and _keys().is_empty(), "fullscreen Ctrl+V falls back to an image with a fresh ID")
	peer.received.emit({"type":"image.end", "clip_id":next, "error":"Upload failed"})
	check(desk.notice.text == "Upload failed", "upload errors reach the desk")
	clipboard = "text"
	for shift: bool in [true, false]:
		peer.frames.clear()
		_chord(KEY_V, false, shift)
		check(peer.frames.size() == 1 and _keys().size() == 1 and str(_keys()[0].text) == "text",
			"both paste shortcuts prefer text over an image, shift=%s" % shift)
	session.free()


func test_image_paste_rejects_empty_and_large_images_and_cancels_on_blur() -> void:
	_seat()
	_grant()
	desk.clipboard_has_image = func() -> bool: return true
	_chord(KEY_V, false, false)
	check(peer.frames.is_empty() and desk.notice.text == "Clipboard empty", "clipboard can change before the read")
	desk.clipboard_get_image = func() -> Image:
		return Image.create_from_data(2048, 2100, false, Image.FORMAT_RGBA8, Crypto.new().generate_random_bytes(2048 * 2100 * 4))
	_chord(KEY_V, false, false)
	check(peer.frames.is_empty() and desk.notice.text == "Image too large", "over 16 MiB encoded never begins")
	desk.clipboard_get_image = func() -> Image: return Image.create_empty(1, 1, false, Image.FORMAT_RGB8)
	_chord(KEY_V, false, false)
	var id: int = peer.frames[0].clip_id
	session.input_focus_changed.emit(false)
	check(peer.frames[-1] == {"v":1, "type":"image.cancel", "clip_id":id}, "blur cancels only the current upload")
	peer.received.emit({"type":"image.end", "clip_id":id, "error":"late"})
	check(not desk.notice.visible, "a late response after blur stays silent")
	session.input_focus_changed.emit(true)
	_chord(KEY_V, false, false)
	var resumed: bool = peer.frames[-1].type == "image.paste" and peer.frames[-1].id > id
	check(resumed, "can paste again after resume")
	session.free()


func test_paste_sends_text_and_shift_enter_between_lines() -> void:
	_seat()
	clipboard = "echo hi"
	_chord(KEY_V, false, false)
	check(_keys().is_empty() and desk.notice.text == "Paste not sent", "paste needs a live grant")
	_grant()
	var started: Array[int] = [0]
	desk.input_started.connect(func() -> void: started[0] += 1)
	var panel := desk.seated_panel
	_drag(desk.handle, _point(panel, Vector2i(0, 0)), _point(panel, Vector2i(4, 0)))
	check(panel.has_selection(), "selection before paste")
	_chord(KEY_V, true, false)
	var keys := _keys()
	var expected := {"v":1, "type":"terminal.key", "agent_key":"a", "input_id":"token", "key":"", "text":"echo hi",
		"shift":false, "ctrl":false, "alt":false}
	check(keys == [expected], "a single line is one terminal.key text frame: %s" % [keys])
	check(not panel.has_selection() and started[0] > 0, "paste clears the selection and interrupts speech")

	peer.frames.clear()
	clipboard = "one\r\ntwo\n\n\tthree\rfour"
	_chord(KEY_V, false, false)
	var sent := _keys().map(func(frame: Dictionary) -> String:
		return "<S-Enter>" if frame.key == "Enter" and frame.shift and frame.text == "" else str(frame.key) + str(frame.text))
	check(sent == ["one", "<S-Enter>", "two", "<S-Enter>", "<S-Enter>", "    three", "<S-Enter>", "four"],
		"multi-line paste puts Shift+Enter between lines: %s" % [sent])
	check(_keys().all(func(frame: Dictionary) -> bool: return not frame.ctrl and not frame.alt and not frame.has("speak")),
		"paste frames carry no Ctrl, Alt or submit")

	for case: Array in [["", "Clipboard empty"], ["ls\u001b[31m", "Cannot paste control characters"],
			["a\u0001b", "Cannot paste control characters"], ["a\u0085b", "Cannot paste control characters"],
			["a\u2028b", "Cannot paste control characters"], ["x".repeat(32769), "Clipboard too long"]]:
		peer.frames.clear()
		clipboard = case[0]
		_chord(KEY_V, false, false)
		check(peer.frames.is_empty() and desk.notice.text == str(case[1]), "refuse %s without sending Ctrl+V" % case[1])
	session.free()
