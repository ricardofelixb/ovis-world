extends "res://tests/case.gd"

const Desk = preload("res://core/terminal/desk_input.gd")
const Fullscreen = preload("res://core/terminal/fullscreen.gd")
const SeatedPanel = preload("res://core/terminal/seated_panel.gd")
const SessionState = preload("res://core/session.gd")

class Peer extends "res://core/link/link.gd":
	var frames: Array[Dictionary] = []
	var clips: Array[int] = []
	func clip(id: int, _wav: PackedByteArray) -> void:
		clips.append(id)
	func send(frame: Dictionary) -> void:
		frames.append(frame)

var peer := Peer.new()
var session := SessionState.new()
var desk := Desk.new()
var row := {"machineId":"m", "terminalId":"t", "paneId":"p", "agentKind":"pi", "freshness":"live",
	"target":{"binding":"one"}, "capabilities":{"send":true, "dictate":true, "speak":true}}


func _seat() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.add_child(session)
	session.link = peer
	peer.state = Peer.State.READY
	session.mirror.apply({"type":"world.snapshot", "rev":1, "agents":{"a":row}, "machines":{"m":{"drive":true}}})
	session.add_child(desk)
	desk.setup(session)
	desk.mic.stream = null
	session.focus("a")


func _ready_input(id := "token") -> void:
	peer.received.emit({"type":"terminal.state", "agent_key":"a", "input_id":id, "ready":true, "message":""})


func _key(code: Key, text := "", shift := false, ctrl := false, down := true) -> InputEventKey:
	var event := InputEventKey.new()
	event.pressed = down
	event.keycode = code
	event.unicode = text.unicode_at(0) if text else 0
	event.shift_pressed = shift
	event.ctrl_pressed = ctrl
	desk.handle(event)
	return event


func test_only_explicit_sit_authorizes_direct_prompt_keys() -> void:
	_seat()
	_ready_input()
	_key(KEY_V, "v")
	check(peer.frames.size() == 1 and str(peer.frames[0].type) == "focus.set", "passive focus only observes")
	desk.begin()
	_key(KEY_ENTER)
	_key(KEY_ESCAPE)
	_key(KEY_V, "v")
	check(peer.frames.size() == 2 and str(peer.frames[1].type) == "terminal.begin", "never queue keys during authorization")
	_ready_input()
	peer.frames.clear()
	_key(KEY_V, "v")
	_key(KEY_W, "W", true)
	_key(KEY_NONE, "雪")
	_key(KEY_TAB)
	_key(KEY_LEFT)
	_key(KEY_ENTER, "", true)
	_key(KEY_KP_ENTER)
	_key(KEY_ENTER)
	check(not desk.mic.recording and peer.frames.size() == 8, "one frame per press")
	for frame in peer.frames:
		check(str(frame.type) == "terminal.key" and str(frame.agent_key) == "a" and str(frame.input_id) == "token", "targeted input")
	check(str(peer.frames[0].text) == "v" and str(peer.frames[1].text) == "W" and str(peer.frames[2].text) == "雪", "ordinary Unicode")
	check(str(peer.frames[3].key) == "Tab" and str(peer.frames[4].key) == "Left", "navigation belongs to the TUI")
	check(str(peer.frames[5].key) == "Enter" and str(peer.frames[5].shift) == "true", "Shift+Enter is a newline")
	for index: int in [6, 7]:
		check(str(peer.frames[index].key) == "Enter" and str(peer.frames[index].shift) == "false", "both Enter keys submit")
	var chord := InputEventKey.new()
	chord.pressed = true
	chord.alt_pressed = true
	chord.keycode = KEY_SPACE
	desk.handle(chord)
	check(peer.frames.size() == 8, "Omarchy owns Alt+Space")
	chord.keycode = KEY_Q
	chord.physical_keycode = KEY_A
	desk.handle(chord)
	check(str(peer.frames[-1].key).to_lower() == "a" and str(peer.frames[-1].alt) == "true", "modified physical key")
	session.free()


func test_silent_seat_and_explicit_resume_only_on_the_monitor() -> void:
	_seat()
	desk.begin()
	check(not desk.notice.visible, "no banner when sitting down")
	_key(KEY_V, "v")
	check(desk.notice.visible and desk.notice.text == "Key not sent", "report a dropped press, not a control prompt")
	_ready_input()
	check(not desk.notice.visible, "no instructions on grant")
	_key(KEY_F11)
	check(not desk.notice.visible, "fullscreen without a help strip")
	_key(KEY_F11)
	desk.close()
	peer.frames.clear()
	var camera := Camera3D.new()
	session.add_child(camera)
	camera.make_current()
	var surface := MeshInstance3D.new()
	surface.mesh = QuadMesh.new()
	surface.position.z = -3
	session.add_child(surface)
	session.terminal_view.mount(surface)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	desk.handle(click)
	check(peer.frames.is_empty(), "a click outside the panel cannot resume")
	click.position = camera.unproject_position(surface.global_position)
	desk.handle(click)
	var types := peer.frames.map(func(frame: Dictionary) -> String: return frame.type)
	check(types == ["terminal.begin"], "resume from the glass without submitting")
	peer.received.emit({"type":"terminal.state", "agent_key":"a", "ready":false, "input_id":"", "message":"Terminal is read-only"})
	check(desk.notice.visible and desk.notice.text == "Terminal is read-only", "only the refusal reason")
	peer.frames.clear()
	_ready_input("late")
	_key(KEY_ESCAPE)
	_key(KEY_W, "w")
	check(peer.frames.is_empty(), "late grant after refusal cannot enable typing")
	_key(KEY_ENTER)
	_ready_input("fresh")
	_key(KEY_W, "w")
	check(str(peer.frames[-1].get("text")) == "w", "explicit retry enables ordinary typing")
	peer.received.emit({"type":"terminal.state", "agent_key":"a", "ready":false, "input_id":"", "message":"Key not delivered"})
	_key(KEY_W, "w")
	check(desk.notice.visible and desk.notice.text == "Key not delivered", "preserve delivery failure after revoke")
	session.free()


func test_vanilla_forwards_ctrl_shift_s_and_keeps_dictation() -> void:
	_seat()
	desk.begin()
	_ready_input()
	_key(KEY_S, "", true, true)
	var forwarded: Dictionary = peer.frames[-1]
	var ctrl: bool = forwarded.get("ctrl", false)
	check(str(forwarded.get("key")).to_lower() == "s" and ctrl, "deliver chord to terminal")
	check(desk._can_dictate(), "speech capability does not gate dictation")
	session.free()


func test_blur_preserves_input_without_arming_speech() -> void:
	_seat()
	session.mirror.machines.m.speech = true
	session.mirror.machines.m.freshness = "live"
	desk.begin()
	_ready_input()
	session.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	session.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
	check(not peer.frames.any(func(f: Dictionary) -> bool: return str(f.type).begins_with("speech.")), "no seat listener")
	check(str(desk._id) == "token", "keep the existing grant")
	session.free()


func test_verified_pane_can_type_without_a_conversation_or_composer() -> void:
	row.target = null
	row.capabilities.send = false
	_seat()
	desk.begin()
	_ready_input()
	_key(KEY_V, "v")
	check(str(peer.frames[-1].get("text")) == "v", "terminal authority is independent of SDK submit")
	row.agentKind = "claude"
	session.mirror.changed.emit()
	check(str(peer.frames[-1].type) == "terminal.end", "occupant changed")
	session.free()


func _dense_grid(cols := 200, rows := 120, seq := 1) -> void:
	var cells := []
	cells.resize(cols * rows)
	cells.fill({"text":"x", "width":1, "flags":0, "fg":null, "bg":null})
	session.terminal_view.receive({"type":"desk.terminal.grid", "seq":seq, "cols":cols, "rows":rows, "cells":cells,
		"cursor":{"visible":true, "x":cols - 1, "y":rows - 3}})


func test_alternate_screen_reverses_immediately_after_ignored_scroll() -> void:
	_check_reversal(0)


func test_clamped_history_reverses_immediately_after_overshoot() -> void:
	_check_reversal(5)


func test_normal_history_reverses_without_skipping_retained_rows() -> void:
	_check_reversal(120)


func _check_reversal(available: int) -> void:
	_seat()
	_dense_grid()
	var view := session.terminal_view
	peer.frames.clear()
	var page := maxi(1, view.monitor.window.size.y - 1)
	var bottom := view.grid_size.y - view.monitor.window.size.y
	var overflow := page - bottom % page
	check(bottom > page and overflow > 5, "exercise both local paging and clamped history")
	for y in range(bottom, -1, -page):
		_key(KEY_PAGEUP, "", true)
		check(view.monitor.window.position.y == maxi(0, y - page), "page through retained rows with one row of overlap")
	check(peer.frames.size() == 1 and str(peer.frames[0].lines) == str(overflow), "request only the overflow")
	available = mini(available, overflow)
	# Alternate screens ignore the request. Normal screens return shifted rows,
	# but never report how much of the request fit in scrollback.
	if available:
		var rows := []
		for y in 120:
			var cells := []
			cells.resize(200)
			cells.fill({"text":str((y - available + 120) % 10), "width":1, "flags":0, "fg":null, "bg":null})
			rows.append({"index":y, "cells":cells})
		view.receive({"type":"desk.terminal.rows", "seq":2, "rows":rows, "cursor":{"visible":false}})
	peer.frames.clear()
	var down := InputEventMouseButton.new()
	down.pressed = true
	down.button_index = MOUSE_BUTTON_WHEEL_DOWN
	desk.handle(down)
	check(view.monitor.window.position.y == 3 and peer.frames.is_empty(), "first notch moves three rows immediately")
	for y in range(6, bottom + 1, 3):
		desk.handle(down)
		check(view.monitor.window.position.y == y and peer.frames.is_empty(), "reverse through retained rows only")
	_key(KEY_PAGEDOWN, "", true)
	check(view.monitor.window.end == view.grid_size, "reach the last retained row without double scrolling")
	check(peer.frames.size() == 1 and str(peer.frames[0].lines) == str(bottom % 3 - page), "send just the remaining page to live output")
	session.free()


func test_monitor_navigation_stays_local_until_history_and_follows_dictation() -> void:
	_seat()
	desk.begin()
	_ready_input()
	_dense_grid()
	var view := session.terminal_view
	var crop := view.monitor
	var initial := crop.window
	var page := maxi(1, initial.size.y - 1)
	check(initial.end == view.grid_size and initial.size.x == view.grid_size.x, "show both edges at the live prompt")
	peer.frames.clear()
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	desk.handle(wheel)
	check(crop.window.position.y == initial.position.y - 3 and peer.frames.is_empty(), "wheel pans locally")
	var remaining := initial.position.y - 3
	while remaining >= page:
		_key(KEY_PAGEUP, "", true)
		remaining -= page
		check(crop.window.position.y == remaining and peer.frames.is_empty(), "page by the visible rows")
	_key(KEY_PAGEUP, "", true)
	check(peer.frames.size() == 1 and str(peer.frames[-1].lines) == str(page - remaining), "send just the overflow")
	_key(KEY_PAGEDOWN, "", true)
	check(peer.frames.size() == 1 and crop.window.position.y == page, "move a page in the retained history grid")
	_key(KEY_END, "", true)
	check(crop.window == initial and str(peer.frames[-1].get("lines")) == "0", "jump to live without submitting")
	peer.frames.clear()
	wheel.ctrl_pressed = true
	desk.handle(wheel)
	check(crop.window.size.x < initial.size.x and crop.window.size.y < initial.size.y and crop.window.end == initial.end, "zoom at the prompt")
	wheel.ctrl_pressed = false
	wheel.shift_pressed = true
	wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	desk.handle(wheel)
	check(crop.window.end.x == 197 and peer.frames.is_empty(), "horizontal pan without sending keys")
	view.receive({"type":"desk.terminal.rows", "seq":2, "rows":[], "cursor":{"visible":true,"x":8,"y":4}})
	check(crop.window.end.x == 197, "output does not displace a manual reading position")
	_key(KEY_SPACE, "", true, true)
	var pcm := PackedVector2Array()
	pcm.resize(4000)
	desk.mic.feed(pcm, 16000)
	_key(KEY_SPACE, "", false, false, false)
	peer.received.emit({"type":"voice.end", "clip_id":peer.clips[0], "error":""})
	check(crop.window.has_point(Vector2i(8, 4)), "return to the inserted draft")
	check(peer.frames.size() == 1 and str(peer.frames[0].type) == "voice.begin", "no automatic submit")
	session.free()


func _open_fullscreen() -> void:
	_key(KEY_F11)
	desk.screen.set_anchors_preset(Control.PRESET_TOP_LEFT)
	desk.screen.size = Vector2(1920, 1080)


func _ctrl_wheel(up: bool) -> void:
	var event := InputEventMouseButton.new()
	event.pressed = true
	event.ctrl_pressed = true
	event.button_index = MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
	desk.handle(event)


func test_fullscreen_fits_native_width_with_a_limit_on_cell_size() -> void:
	_seat()
	_dense_grid()
	_open_fullscreen()
	var screen := desk.screen
	check(is_equal_approx(screen.cell_width, 1920.0 / 206), "retain 200-column pitch at 1920px")
	_dense_grid(94, 76, 2)
	var reference := screen.cell_width
	var coverage := reference * 94 / screen.size.x
	check(coverage > 0.65 and coverage < 0.66, "94 columns should fill about 65%% of F11, got %.1f%%" % (100 * coverage))
	check(screen.window == Rect2i(0, 37, 94, 39),
		"keep whole rows around the prompt")
	screen.size = Vector2(1280, 720)
	check(is_equal_approx(screen.cell_width * 94 / screen.size.x, coverage), "recalculate pitch on window resize")
	screen.size = Vector2(1920, 1080)
	_dense_grid(80, 24, 3)
	check(screen.cell_width == reference and reference * 80 > screen.size.x * 0.55 and screen.window == Rect2i(0, 0, 80, 24),
		"show all 24 rows at a legible width without stretching")
	peer.frames.clear()
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	desk.handle(wheel)
	check(peer.frames.size() == 1 and str(peer.frames[0].lines) == "3", "short grids request history immediately")
	_key(KEY_END, "", true)
	_ctrl_wheel(true)
	check(is_equal_approx(screen.cell_width, reference * 1.2), "zoom changes pitch even when all cells still fit")
	_ctrl_wheel(false)
	check(is_equal_approx(screen.cell_width, reference), "undo zoom")
	_ctrl_wheel(false)
	check(is_equal_approx(screen.cell_width, reference / 1.2), "zoom out adds paper")
	_key(KEY_0, "", false, true)
	check(screen.cell_width > reference and screen.window.size == Vector2i(80, 24), "explicit fit can enlarge")
	_key(KEY_0, "", false, true)
	check(screen.cell_width == reference, "leave fit at baseline")
	_dense_grid(8, 3, 4)
	check(screen.cell_width == reference and screen.window.size == Vector2i(8, 3), "tiny grids do not get giant text")
	var seq := 4
	for grid: Vector2i in [Vector2i(94, 33), Vector2i(96, 34), Vector2i(120, 40), Vector2i(139, 45),
			Vector2i(140, 45), Vector2i(141, 45), Vector2i(160, 45), Vector2i(268, 45)]:
		seq += 1
		_dense_grid(grid.x, grid.y, seq)
		if grid.x <= 140:
			check(screen.cell_width == reference and screen.window.size == Vector2i(grid.x, mini(grid.y, 39)),
				"%s uses the same F11 pitch through 140 columns" % grid)
		else:
			check(screen.window.size.x == grid.x and is_equal_approx(screen.cell_width * grid.x, screen.size.x / 1.03),
				"%s fills F11 with both edges padded" % grid)
	session.free()


func test_desk_zoom_out_adds_paper_even_when_every_row_fits() -> void:
	_seat()
	var view := session.terminal_view
	var surface := MeshInstance3D.new()
	view.mount(surface)
	peer.frames.clear()
	var seq := 0
	for grid: Vector2i in [Vector2i(94, 33), Vector2i(96, 34), Vector2i(80, 24), Vector2i(120, 40),
			Vector2i(140, 41), Vector2i(160, 45), Vector2i(200, 50), Vector2i(1000, 50)]:
		seq += 1
		_dense_grid(grid.x, grid.y, seq)
		var glass := surface.material_override as StandardMaterial3D
		var initial := glass.uv1_scale
		var offset := glass.uv1_offset
		var texture := view.size
		_ctrl_wheel(false)
		var scale := glass.uv1_scale
		check(absf(scale.x / initial.x - 1.2) < 0.015 and absf(scale.y / initial.y - 1.2) < 0.015,
			"%s zooms out one whole step beyond fit" % grid)
		var end := glass.uv1_offset + scale
		check(glass.uv1_offset.x >= 0 and glass.uv1_offset.y >= 0 and end.x <= 1.00001 and end.y <= 1.00001,
			"%s never samples repeated rows or columns" % grid)
		check(view.monitor.window == Rect2i(Vector2i.ZERO, grid) and view.grid_size == grid,
			"%s stays fully visible without resizing the PTY" % grid)
		_ctrl_wheel(false)
		check(glass.uv1_scale == scale and view.size == texture and texture.x <= 8192 and texture.y <= 4608,
			"%s stops at the reserved margin without reallocating" % grid)
		_ctrl_wheel(true)
		check(glass.uv1_scale == initial and glass.uv1_offset == offset, "%s reverses to the exact frame" % grid)
	check(peer.frames.is_empty(), "desk zoom stays local")
	surface.free()
	session.free()


func test_helper_monitor_zooms_from_the_reference_pitch_and_keeps_it_on_refresh() -> void:
	row.helper = true
	_seat()
	var view := session.terminal_view
	var surface := MeshInstance3D.new()
	view.mount(surface)
	var cells := []
	cells.resize(94 * 76)
	cells.fill({"text":" ", "width":1, "fg":null, "bg":null})
	cells[10 * 94] = {"text":"x", "width":1, "fg":null, "bg":null}
	var grid := {"type":"desk.terminal.grid", "seq":1, "cols":94, "rows":76, "cells":cells,
		"cursor":{"visible":false, "x":93, "y":75}}
	view.receive(grid)
	var glass := surface.material_override as StandardMaterial3D
	var initial := glass.uv1_scale
	var previous := initial
	peer.frames.clear()
	for step in 5:
		_ctrl_wheel(true)
		var ratio := previous.y / glass.uv1_scale.y
		check(ratio > 1.1 and ratio < 1.3, "monitor zoom step %d changes pitch gradually: %f" % [step, ratio])
		check(view.monitor.window.has_point(Vector2i(0, 10)), "follow helper body, not hidden caret")
		if step == 0:
			check(view.monitor.window.size.x == 94, "zoom through paper before cropping text")
		previous = glass.uv1_scale
	_open_fullscreen()
	var screen := desk.screen
	var reference := screen.cell_width
	_ctrl_wheel(true)
	grid.seq = 2
	view.receive(grid)
	check(glass.uv1_scale == previous and view.monitor.window.size.x < 94, "refresh retains zoom into columns")
	check(is_equal_approx(screen.cell_width, reference * 1.2) and screen.window.has_point(Vector2i(0, 10)),
		"F11 retains its own zoom and follows the helper body on refresh")
	_key(KEY_F11)
	for step in 5:
		_ctrl_wheel(false)
	check(glass.uv1_scale == initial and peer.frames.is_empty(), "return to baseline without host input")
	surface.free()
	session.free()


func test_narrow_detached_footer_keeps_the_body_and_real_caret_on_both_displays() -> void:
	_seat()
	var view := session.terminal_view
	var seq := 0
	for cols: int in [94, 8]:
		var cells := []
		cells.resize(cols * 76)
		cells.fill({"text":" ", "width":1, "fg":null, "bg":null})
		for y: int in [25, 68, 70, 75]:
			cells[y * cols] = {"text":"x", "width":1, "fg":null, "bg":null}
		seq += 1
		view.receive({"type":"desk.terminal.grid", "seq":seq, "cols":cols, "rows":76, "cells":cells,
			"cursor":{"visible":true, "x":cols - 1, "y":73}})
		_open_fullscreen()
		var screen := desk.screen
		check(view.monitor.footer_rows == 8 and screen.footer_rows == 8, "keep all eight rows including the caret")
		for crop: Rect2i in [view.monitor.window, screen.window]:
			check(crop.position.x == 0 and crop.end.x == cols and crop.position.y <= 25 and crop.end.y - 8 > 25,
				"show actual output above the footer without cropping the rightmost caret")
		screen.size = Vector2(1920, 300)
		check(screen.footer_rows == 8 and screen.window.position.y <= 25 and screen.window.end.y - 8 > 25,
			"resizing F11 to a shallow window must not hide the footer or the body")
		_key(KEY_F11)
	session.free()


func test_helper_keeps_context_as_output_reaches_the_bottom_crop() -> void:
	row.parentKey = "lead"
	_seat()
	_dense_grid()
	_open_fullscreen()
	var view := session.terminal_view
	var screen := desk.screen
	check(view.monitor.window.end == view.grid_size and screen.window.end == view.grid_size, "dense helpers follow the prompt")
	var blank := []
	blank.resize(200)
	blank.fill({"text":" ", "width":1, "flags":0, "fg":null, "bg":null})
	var gap := []
	for y in range(62, 114):
		gap.append({"index":y, "cells":blank})
	view.receive({"type":"desk.terminal.rows", "seq":2, "rows":gap, "cursor":view.cursor})
	check(view.monitor.window.position.y == 18, "keep 43 rows of context above row 61")
	var output := blank.duplicate()
	output[0] = {"text":"x", "width":1, "flags":0, "fg":null, "bg":null}
	var seq := 2
	for y in range(62, 115):
		seq += 1
		var monitor_top := view.monitor.window.position.y
		var full_top := screen.window.position.y
		view.receive({"type":"desk.terminal.rows", "seq":seq, "rows":[{"index":y, "cells":output}], "cursor":view.cursor})
		check(view.monitor.window.position.y == mini(monitor_top + 1, 120 - view.monitor.window.size.y)
			and screen.window.position.y == mini(full_top + 1, 120 - screen.window.size.y),
			"one new output row at %d advances each view by one until the bottom" % y)
	check(view.monitor.footer_rows == 0 and screen.footer_rows == 0, "return to contiguous rows as the gap closes")
	session.free()


func test_follow_keeps_output_and_detached_composer_together_on_helpers_and_leads() -> void:
	row.helper = true
	_seat()
	peer.received.connect(session._terminal_frame)
	var view := session.terminal_view
	var surface := MeshInstance3D.new()
	view.mount(surface)
	var cells := []
	var footer := ["| working", "────────", "> ", "────────", "~/project", "Pi"]
	for y in 120:
		var line := "output %d" % y if y in range(1, 11) else ""
		if y >= 114:
			line = footer[y - 114]
		for ch in line.rpad(200):
			cells.append({"text":ch, "width":1, "flags":0, "fg":null, "bg":null})
	var grid := {"v":1, "type":"desk.terminal.grid", "agent_key":"a", "seq":1, "cols":200, "rows":120,
		"cells":cells, "cursor":{"visible":true, "x":2, "y":116}}
	peer.receive(grid)
	var initial := view.monitor.window
	check(initial.size == Vector2i(200, 58) and initial.has_point(Vector2i(0, 10)), "show work at readable width on attach")
	var split := surface.material_override as ShaderMaterial
	check(split != null and is_same(split.get_shader_parameter(&"grid"), view.get_texture()), "sample the original grid")
	_open_fullscreen()
	var screen := desk.screen
	var full := screen.window
	check(full.size.x == 200 and full.size.y < 60 and full.has_point(Vector2i(0, 10)), "F11 shows the same work")
	var spinner := cells.slice(114 * 200, 115 * 200, 1, true)
	spinner[0].text = "/"
	var patch := {"v":1, "type":"desk.terminal.rows", "agent_key":"a", "seq":2,
		"rows":[{"index":114, "cells":spinner}], "cursor":{"visible":false}}
	peer.receive(patch)
	check(view.monitor.window == initial and screen.window == full, "a spinner and hidden cursor do not move either view")
	check(view.monitor.footer_rows == 6 and screen.footer_rows == 6, "keep the real spinner through the last row")
	_ctrl_wheel(true)
	check(screen.footer_rows == 0 and view.monitor.footer_rows == 6, "zoom only the overlay into a contiguous grid")
	_key(KEY_0, "", false, true)
	check(screen.footer_rows == 0 and screen.window.size == view.grid_size, "fit samples the entire grid once")
	_key(KEY_0, "", false, true)
	check(screen.footer_rows == 6 and screen.window == full, "leave fit at default framing")
	patch.seq = 3
	patch.rows = [{"index":60, "cells":cells.slice(200, 400)}]
	view.compile_frame(patch)
	peer.receive(patch)
	check(view.monitor.window.has_point(Vector2i(0, 60)) and screen.window.has_point(Vector2i(0, 60)), "follow new body rows")
	_key(KEY_F11)
	_key(KEY_PAGEDOWN, "", true)
	var panned_monitor := view.monitor.window
	_key(KEY_F11)
	_key(KEY_PAGEDOWN, "", true)
	var panned := screen.window
	check(view.monitor.footer_rows == 0 and screen.footer_rows == 0, "manual reading shows contiguous rows")
	grid.seq = 4
	view.compile_frame(grid)
	peer.receive(grid)
	check(screen.window == panned and view.monitor.window == panned_monitor and not panned.has_point(Vector2i(0, 10)),
		"a new grid respects manual pan on both displays")
	_key(KEY_END, "", true)
	check(screen.window == full and view.monitor.window == initial, "resume on helper output")
	var erased := []
	for y in range(1, 11):
		erased.append({"index":y, "cells":cells.slice(0, 200)})
	peer.receive({"v":1, "type":"desk.terminal.rows", "agent_key":"a", "seq":5, "rows":erased, "cursor":{"visible":false}})
	check(view.monitor.window.end == view.grid_size and screen.window.end == view.grid_size, "show the footer when there is no work")
	session.mirror.agents.lead = {"agentKind":"pi"}
	session.focus("lead")
	grid.agent_key = "lead"
	peer.receive(grid)
	check(surface.material_override == split and view.monitor.footer_rows == 6,
		"3D monitor samples the lead footer with the live caret")
	_key(KEY_F11)
	check(view.monitor.window == initial and screen.window == full, "show the same output on a lead without losing the composer")
	check(surface.material_override != split and view.monitor.footer_rows == 6 and screen.footer_rows == 6,
		"F11 blanks 3D monitor while both views keep the lead footer crop")
	_key(KEY_F11)
	check(surface.material_override == split, "exiting F11 restores live split shader on 3D monitor")
	_ctrl_wheel(true)
	var zoomed := view.monitor.window
	grid.seq = 5
	peer.receive(grid)
	check(view.monitor.window == zoomed and surface.material_override is StandardMaterial3D,
		"a lead repaint keeps the zoomed contiguous grid")
	_ctrl_wheel(false)
	_key(KEY_PAGEDOWN, "", true)
	grid.seq = 6
	peer.receive(grid)
	check(view.monitor.footer_rows == 0 and not view.monitor.following, "a lead repaint respects manual pan")
	_key(KEY_END, "", true)
	check(view.monitor.window == initial and view.monitor.footer_rows == 6, "resume default follow")
	_key(KEY_F11)
	session.focus("")
	check(view.monitor.footer_rows == 0 and screen.footer_rows == 0 and not surface.material_override,
		"clear both samples on focus loss")
	surface.free()
	session.free()


func test_f11_toggles_fullscreen_without_replacing_the_grid_or_grant() -> void:
	_seat()
	desk.begin()
	_ready_input()
	_dense_grid()
	var view := session.terminal_view
	var original := view.size
	peer.frames.clear()
	_open_fullscreen()
	var screen := desk.screen
	check(screen.visible and screen.window.end == Vector2i(200, 120), "follow bottom prompt")
	var columns := screen.desired_grid(session.comfort.number("terminal_font_size")).x
	check(screen.window.size.x == mini(columns, 200) and screen.window.size.y < 60,
		"crop the unresized grid to the requested width")
	_key(KEY_PAGEUP, "", true)
	check(screen.window.position.y < 20, "pan local rows first")
	_key(KEY_0, "", false, true)
	check(screen.window.size == view.grid_size, "fit all")
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	desk.handle(wheel)
	check(str(peer.frames[-1].lines) == "3", "scroll remote history at top")
	_key(KEY_0, "", false, true)
	screen.size = Vector2(1280, 720)
	view.receive({"type":"desk.terminal.rows", "seq":2, "rows":[], "cursor":{"visible":false}})
	check(screen.window.end.y == 120, "hidden cursor follows latest")
	wheel.ctrl_pressed = true
	desk.handle(wheel)
	check(screen.window.size.x < 200, "zoom")
	_key(KEY_F11)
	check(not screen.visible and view.size == original, "F11 restores without resize")
	_key(KEY_V, "v")
	check(str(peer.frames[-1].text) == "v", "retain same input grant")
	session.free()


func _pad(button: JoyButton, pressed: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = pressed
	desk.handle(event)


func test_fullscreen_history_can_return_to_live_without_sending_a_key() -> void:
	_seat()
	desk.begin()
	_ready_input()
	peer.frames.clear()
	_key(KEY_F11)
	_key(KEY_PAGEUP, "", true)
	_key(KEY_END, "", true)
	check(str(peer.frames[-1].type) == "terminal.scroll" and str(peer.frames[-1].get("lines")) == "0", "jump to latest")
	peer.state = Peer.State.RECONNECTING
	check(not desk.screen.visible, "never leave a stale prompt in fullscreen")
	_key(KEY_F11)
	check(not desk.screen.visible and desk.notice.visible, "no blank fullscreen while disconnected")
	session.free()


func test_waiting_for_first_paint_does_not_abandon_a_deliberate_sit() -> void:
	_seat()
	desk.begin()
	peer.received.emit({"type":"desk.terminal.status", "agent_key":"a", "message":"Waiting for terminal output"})
	_key(KEY_ENTER)
	check(peer.frames.size() == 2, "no cancel or second request while awaiting the initial grid")
	_ready_input()
	_key(KEY_V, "v")
	check(str(peer.frames[-1].get("text")) == "v", "ready after a slow first grid")
	peer.received.emit({"type":"desk.terminal.status", "agent_key":"a", "message":"Terminal closed"})
	_key(KEY_V, "v")
	check(str(peer.frames[-1].type) == "terminal.end", "loss closes a live grant")
	session.free()


func test_prompt_change_cancels_dictation_without_stealing_tui_input() -> void:
	_seat()
	desk.begin()
	_ready_input()
	_pad(JOY_BUTTON_RIGHT_SHOULDER, true)
	check(desk.mic.recording, "shoulder starts recording")
	row.pendingPrompt = true
	session.mirror.changed.emit()
	check(str(peer.frames[-1].type) == "voice.cancel" and not desk.mic.recording, "stop on approval")
	_key(KEY_SPACE, "", true, true)
	check(not desk.mic.recording, "no recording into an approval")
	_key(KEY_UP)
	check(str(peer.frames[-1].get("key")) == "Up", "TUI still owns navigation")
	session.free()


func test_dictation_is_bound_on_press_and_never_submits() -> void:
	_seat()
	desk.begin()
	_ready_input()
	peer.frames.clear()
	_key(KEY_SPACE, " ")
	_key(KEY_SPACE, "", true, true)
	check(desk.mic.recording and str(peer.frames[0].text) == " ", "only chord records")
	var start := peer.frames[-1]
	check(str(start.type) == "voice.begin" and str(start.get("input_id")) == "token" and str(start.agent_key) == "a", "bind before audio")
	var pcm := PackedVector2Array()
	pcm.resize(4000)
	desk.mic.feed(pcm, 16000)
	_key(KEY_CTRL, "", true, false, false)
	_key(KEY_SPACE, "", false, false, false)
	check(not desk.mic.recording and peer.clips == [start.get("clip_id")], "release in any order")
	_key(KEY_ENTER)
	check(peer.frames.size() == 2, "no submission while transcribing")
	peer.received.emit({"type":"voice.end", "clip_id":start.get("clip_id"), "error":"Insertion failed"})
	check(desk.notice.text.contains("Insertion failed"), "show insertion errors")
	session.comfort.values.toggle_push_to_talk = true
	_pad(JOY_BUTTON_X, true)
	_pad(JOY_BUTTON_X, false)
	check(desk.mic.recording, "controller toggle")
	desk.mic.feed(pcm, 16000)
	_pad(JOY_BUTTON_X, true)
	check(not desk.mic.recording and peer.clips.size() == 2, "toggle finishes once")
	_pad(JOY_BUTTON_B, true)
	check(str(peer.frames[-1].type) == "voice.cancel", "cancel pending insertion")
	_pad(JOY_BUTTON_A, true)
	check(str(peer.frames[-1].key) == "Enter", "controller explicit submit")
	_key(KEY_SPACE, "", true, true)
	peer.frames.clear()
	session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	session.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	_key(KEY_SPACE, "", false, false, false)
	var types := peer.frames.map(func(frame: Dictionary) -> String: return frame.type)
	check(not desk.mic.recording and types == ["voice.cancel"], "blur cancels recording once without releasing the grant")
	check(peer.clips.size() == 2, "never send a cancelled take")
	session.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
	_key(KEY_SPACE, "", true, true)
	desk.mic.feed(pcm, 16000)
	_key(KEY_SPACE, "", true, true)
	check(not desk.mic.recording and peer.clips.size() == 3, "clip awaits insertion")
	peer.frames.clear()
	session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	peer.received.emit({"type":"voice.end", "clip_id":peer.clips[-1], "error":""})
	check(peer.frames.map(func(frame: Dictionary) -> String: return frame.type) == ["voice.cancel"]
		and not desk.notice.visible and desk._id == "token", "blur cancels pending insertion and ignores its late receipt")
	session.free()


func test_seated_dictation_shows_30s_countdown_and_transcribes_on_timeout() -> void:
	_seat()
	desk.begin()
	_ready_input()
	var pcm := PackedVector2Array()
	pcm.resize(4000)
	_key(KEY_SPACE, "", true, true)
	check(desk.mic.recording and desk._glyph.text == "●  Listening   ·   Esc cancel", "initial seated listening label has no countdown")
	desk.mic.feed(pcm, 16000)
	desk.mic._deadline = Time.get_ticks_msec() + 29500
	desk.mic._process(0.016)
	check(desk.mic.recording and desk._glyph.text == "●  Listening · 30s left   ·   Esc cancel",
		"seated listening label shows 30s countdown: " + desk._glyph.text)
	desk.mic._deadline = Time.get_ticks_msec() - 1
	desk.mic._process(0.016)
	check(not desk.mic.recording and peer.clips.size() == 1 and "Transcribing" in desk.notice.text,
		"seated timeout still transcribes and sends clip without cancelling")
	check(not peer.frames.any(func(frame: Dictionary) -> bool: return frame.type == "voice.cancel"),
		"seated timeout does not emit voice.cancel")
	peer.received.emit({"type":"voice.end", "clip_id":peer.clips[-1], "error":""})
	_key(KEY_SPACE, "", true, true)
	check(desk.mic.recording and desk._glyph.text == "●  Listening   ·   Esc cancel",
		"next seated take resets listening label: " + desk._glyph.text)
	session.free()


func test_grant_loss_during_blur_requires_a_new_gesture() -> void:
	_seat()
	for reason: String in ["denied", "different grant", "permission", "identity"]:
		desk.begin()
		_ready_input()
		session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
		match reason:
			"denied": peer.received.emit({"type":"terminal.state", "agent_key":"a", "ready":false, "input_id":"", "message":"Revoked"})
			"different grant": _ready_input("replacement")
			"permission":
				session.mirror.machines.m.drive = false
				session.mirror.changed.emit()
			"identity":
				row.target = {"binding":"other"}
				session.mirror.changed.emit()
		check(str(peer.frames[-1].type) == "terminal.end" and desk._id.is_empty(), "release while blurred: " + reason)
		peer.frames.clear()
		_ready_input()
		session.mirror.machines.m.drive = true
		session.mirror.changed.emit()
		session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
		_ready_input("stale")
		_key(KEY_V, "v")
		check(peer.frames.is_empty(), "return never re-arms a lost grant: " + reason)
	_ready_input("second")
	_key(KEY_V, "v")
	row.agentKind = null
	_key(KEY_ENTER)
	row.agentKind = "pi"
	session.mirror.changed.emit()
	check(peer.frames.is_empty(), "no keyboard or automatic upgrade while observing")
	_key(KEY_PAGEUP, "", true)
	_key(KEY_PAGEDOWN, "", true)
	check(peer.frames.size() == 2 and str(peer.frames[0].lines) == "1" and str(peer.frames[1].lines) == "-1", "observe scroll")
	desk.begin()
	_ready_input("third")
	session.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	peer.state = Peer.State.RECONNECTING
	peer.frames.clear()
	peer.state = Peer.State.READY
	session.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_ready_input("third")
	_key(KEY_W, "w")
	check(peer.frames.is_empty(), "no replay on reconnect")
	session.free()


func test_mouse_motion_skips_validation_while_preserving_seated_behavior() -> void:
	_seat()
	desk.begin()
	_ready_input()
	peer.frames.clear()
	var motion := InputEventMouseMotion.new()
	check(not desk.handle(motion), "idle seated mouse motion is not consumed")
	# Mutate identity without emitting mirror.changed: mouse motion must not
	# invoke _validate(), while non-motion input still validates.
	row.agentKind = "claude"
	check(not desk.handle(motion), "mouse motion skips _validate")
	check(peer.frames.is_empty() and desk._id == "token", "grant stays untouched on mouse motion")
	row.agentKind = "pi"
	_key(KEY_SPACE, "", true, true)
	check(desk.mic.recording and desk.handle(motion), "mouse motion is consumed while dictating")
	peer.frames.clear()
	_key(KEY_ESCAPE)
	check(not desk.mic.recording and peer.frames == [{"v":1, "type":"voice.cancel"}],
		"Escape cancels dictation without sending a terminal key")
	desk.visible = false
	check(desk.handle(motion), "mouse motion is consumed when desk input is hidden")
	desk.visible = true
	desk.begin()
	_ready_input("second")
	peer.frames.clear()
	row.agentKind = "claude"
	_key(KEY_V, "v")
	check(str(peer.frames[-1].type) == "terminal.end", "non-motion input still validates")
	session.free()


func test_seated_panel_routes_navigation_and_yields_to_f11() -> void:
	_seat()
	desk.begin()
	_ready_input()
	var surface := MeshInstance3D.new()
	var idle := StandardMaterial3D.new()
	surface.material_override = idle
	session.add_child(surface)
	session.terminal_view.mount(surface)
	_dense_grid()
	var live_glass := surface.material_override as StandardMaterial3D
	check(live_glass != null and live_glass.albedo_texture == session.terminal_view.get_texture(), "live glass before seated panel")
	var panel := desk.seated_panel
	check(panel.get_index() < desk.screen.get_index() and desk.screen.get_index() < desk.notice.get_index(),
		"seated_panel mounts below F11 screen and notice")
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = Vector2(1920, 1080)
	desk.open_seated(true)
	panel.advance(0.2)
	check(panel.visible and panel.is_active() and not desk.screen.visible, "open_seated shows floating 2D panel")
	var mat := surface.material_override as StandardMaterial3D
	check(mat != null and mat != idle and mat.albedo_texture == null, "3D monitor is blanked while seated panel is open")

	# Navigation routes to seated_panel while F11 screen is closed.
	var view := session.terminal_view
	var mon_before := view.monitor.window
	var top_before := panel.window.position.y
	var wheel := InputEventMouseButton.new()
	wheel.pressed = true
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	desk.handle(wheel)
	check(panel.window.position.y == top_before - 3 and view.monitor.window == mon_before,
		"wheel pans seated_panel instead of 3D monitor")
	var base_w := panel.cell_width
	_ctrl_wheel(true)
	check(panel.cell_width > base_w, "Ctrl+wheel zooms seated_panel")
	_key(KEY_0, "", false, true)
	check(panel.window.size == view.grid_size, "Ctrl+0 fits seated_panel")
	_key(KEY_0, "", false, true)
	check(is_equal_approx(panel.cell_width, base_w), "second Ctrl+0 restores baseline pitch")
	_key(KEY_PAGEUP, "", true)
	check(panel.window.position.y < top_before, "Shift+PageUp pages seated_panel")
	_key(KEY_END, "", true)
	check(panel.window.end == view.grid_size, "Shift+End jumps seated_panel to live")

	desk.suspend(true)
	check(not panel.visible and panel.is_active(), "suspend hides seated_panel without closing it")
	check(surface.material_override == live_glass, "suspending seated panel restores live 3D monitor")
	desk.suspend(false)
	check(panel.visible, "unsuspend restores seated_panel")
	check((surface.material_override as StandardMaterial3D).albedo_texture == null, "unsuspending seated panel blanks 3D monitor again")

	# F11 hides the seated panel and survives suspension.
	_key(KEY_F11)
	check(desk.screen.visible and not panel.visible, "F11 hides seated_panel while screen is active")
	check((surface.material_override as StandardMaterial3D).albedo_texture == null, "F11 keeps 3D monitor blanked")
	desk.suspend(true)
	check(not desk.screen.visible and not panel.visible, "suspend hides both screen and seated_panel")
	check(surface.material_override == live_glass, "suspending F11 restores live 3D monitor")
	desk.suspend(false)
	check(desk.screen.visible and not panel.visible, "unsuspend restores F11 without exposing seated_panel behind it")
	check((surface.material_override as StandardMaterial3D).albedo_texture == null, "restoring F11 blanks 3D monitor again")
	var back := InputEventJoypadButton.new()
	back.button_index = JOY_BUTTON_B
	back.pressed = true
	check(desk.handle(back), "gamepad Back exits F11")
	check(not desk.screen.visible and panel.visible, "exiting F11 restores seated_panel")
	check((surface.material_override as StandardMaterial3D).albedo_texture == null, "returning to seated panel keeps 3D monitor blanked")
	check(not desk.handle(back), "Back at the seated panel falls through to stand up")
	desk.close()
	check(surface.material_override == live_glass, "closing without departing restores live 3D monitor")
	session.depart()
	check(surface.material_override == idle, "depart restores idle monitor material")
	session.free()


func test_seated_panel_click_resume_margin_stand_fold_and_blur() -> void:
	_seat()
	_dense_grid()
	var panel := desk.seated_panel
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = Vector2(1920, 1080)
	var stand_calls: Array[int] = [0]
	desk.stand_requested.connect(func() -> void: stand_calls[0] += 1)
	desk.open_seated(true)
	panel.advance(0.2)
	peer.frames.clear()

	# Clicking dimmed margin outside panel requests stand without resuming input.
	var click := InputEventMouseButton.new()
	click.pressed = true
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = Vector2(4, 4)
	check(desk.handle(click), "margin click is handled")
	check(stand_calls[0] == 1 and peer.frames.is_empty(), "margin click requests stand without begin()")

	# Clicking inside panel when _owner is empty calls begin() and queues resize cleanly.
	click.position = panel.target_rect().get_center()
	check(desk.handle(click), "inside panel click is handled")
	check(stand_calls[0] == 1 and peer.frames.size() == 2 and str(peer.frames[0].type) == "terminal.begin"
		and str(peer.frames[1].type) == "terminal.resize",
		"clicking inside seated_panel resumes input and sends immediate resize")
	_ready_input()

	# Fold preserves animation across paired session.depart(), then finishes and frees snapshot.
	var resized: Vector2i = panel._requested_grid
	_dense_grid(resized.x, resized.y, 2)
	peer.frames.clear()
	desk.fold_seated(false)
	session.depart()
	check(panel.visible and panel.is_folding() and panel.has_snapshot(),
		"fold_seated survives paired session.depart() with snapshot intact")
	check(peer.frames.size() >= 1 and str(peer.frames[0].type) == "terminal.end", "fold_seated ends input grant")

	# Blur mid-fold immediately hides and frees snapshot with zero animation.
	session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(not panel.visible and not panel.is_folding() and not panel.has_snapshot(),
		"blur mid-fold immediately clears panel and snapshot")
	session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)

	session.free()


func test_focus_loss_keeps_the_seated_terminal_and_grant_live() -> void:
	_seat()
	desk.seated_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	desk.seated_panel.size = Vector2(1920, 1080)
	desk.open_seated(true)
	desk.begin()
	_ready_input("original")
	_key(KEY_V, "v")
	_dense_grid()
	_ctrl_wheel(true)
	_key(KEY_PAGEUP, "", true)
	var crop := desk.seated_panel.window
	var pitch := desk.seated_panel.cell_width
	var view := session.terminal_view
	var paints: Array[int] = [0]
	view.painted.connect(func() -> void: paints[0] += 1)
	peer.frames.clear()
	session.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	session.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	check(desk.seated_panel.visible and session.focused_agent_key == "a" and desk._id == "original",
		"blur keeps the seated panel, watch, and grant")
	check(paints[0] == 0 and peer.frames.is_empty(), "blur neither repaints nor sends frames")
	view.receive({"type":"desk.terminal.rows", "seq":2, "rows":[], "mouse":true, "cursor":{"visible":true,"x":6,"y":117}})
	check(paints[0] == 1 and str(view.cursor.get("x")) == "6", "incremental terminal output still paints during blur")
	_key(KEY_ENTER)
	_pad(JOY_BUTTON_A, true)
	_ctrl_wheel(false)
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	desk.handle(wheel)
	session.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	_key(KEY_W, "w")
	check(peer.frames.is_empty(), "no key, controller, or wheel input until both focus sources return")
	session.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
	session.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
	check(desk.seated_panel.visible and desk.seated_panel.window == crop and desk.seated_panel.cell_width == pitch,
		"focus return preserves the panel, scroll, and zoom")
	check(paints[0] == 1 and peer.frames.is_empty(), "return does not repaint, resize, re-begin, or send Enter")
	for code: Key in [KEY_V, KEY_W]:
		var held := InputEventKey.new()
		held.pressed = true
		held.echo = true
		held.keycode = code
		held.unicode = code + 32
		desk.handle(held)
	check(peer.frames.is_empty(), "pre-blur and blurred key repeats stay cleared on the retained grant")
	_key(KEY_W, "w")
	check(peer.frames.size() == 1 and str(peer.frames[0].type) == "terminal.key" and str(peer.frames[0].input_id) == "original",
		"only a new press on the original grant reaches the terminal")
	session.free()


func test_read_only_fullscreen_survives_blur_but_not_departure() -> void:
	_seat()
	session.mirror.apply({"type":"world.snapshot", "rev":2, "agents":{"a":row}, "machines":{"m":{"drive":false}}})
	desk.open_seated(true)
	_key(KEY_F11)
	_dense_grid()
	_ctrl_wheel(true)
	_key(KEY_PAGEUP, "", true)
	var crop := desk.screen.window
	var pitch := desk.screen.cell_width
	peer.frames.clear()
	session.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	_key(KEY_F11)
	_key(KEY_END, "", true)
	check(desk.screen.visible and desk.seated_panel.is_active() and not desk.seated_panel.visible,
		"fullscreen stays open over the seated helper panel")
	session.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	check(desk.screen.visible and desk.screen.window == crop and desk.screen.cell_width == pitch,
		"read-only fullscreen keeps scroll and zoom on return")
	_key(KEY_ESCAPE)
	check(desk.screen.visible and peer.frames.is_empty(), "read-only Escape stays fullscreen and sends nothing")
	session.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	session.depart()
	peer.frames.clear()
	session.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	check(peer.frames.is_empty() and not desk.seated_panel.is_active() and not desk.screen.visible,
		"return does not undo actual departure")
	session.free()


func test_wheel_routes_to_terminal_wheel_when_tui_tracks_mouse_or_alternate_and_granted() -> void:
	_seat()
	var view := session.terminal_view
	var panel := desk.seated_panel
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = Vector2(1920, 1080)
	var cells := []
	cells.resize(200 * 120)
	cells.fill({"text":"x", "width":1, "flags":0, "fg":null, "bg":null})
	view.receive({"type":"desk.terminal.grid", "seq":1, "cols":200, "rows":120, "cells":cells,
		"mouse":true, "alternate":false, "cursor":{"visible":true, "x":0, "y":119}})
	check(view.mouse_tracking and not view.alternate_screen, "grid stores mouse_tracking and alternate_screen")

	desk.open_seated(true)
	panel.advance(0.2)
	peer.frames.clear()

	# Observing (no grant): wheel stays local pan even when mouse_tracking is active.
	var top_before := panel.window.position.y
	var wheel := InputEventMouseButton.new()
	wheel.pressed = true
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.position = panel.target_rect().get_center()
	desk.handle(wheel)
	check(panel.window.position.y == top_before - 3 and peer.frames.is_empty(),
		"observe-only wheel pans locally instead of sending terminal.wheel")
	_key(KEY_END, "", true)
	peer.frames.clear()

	# Grant input: wheel now routes to terminal.wheel with coordinates and no local crop-panning.
	desk.begin()
	_ready_input("wheel-lease")
	peer.frames.clear()
	top_before = panel.window.position.y
	var expected_cell := panel.cell_at(wheel.position)
	wheel.alt_pressed = true
	desk.handle(wheel)
	check(panel.window.position.y == top_before, "granted mouse-tracking wheel does not pan local crop")
	check(peer.frames.size() == 1 and str(peer.frames[0].type) == "terminal.wheel", "sends terminal.wheel")
	check(str(peer.frames[0].agent_key) == "a" and str(peer.frames[0].input_id) == "wheel-lease", "targets granted agent")
	check(str(peer.frames[0].delta) == "1" and str(peer.frames[0].col) == str(expected_cell.x) and str(peer.frames[0].row) == str(expected_cell.y),
		"encodes delta=1 and seated panel cell coordinates")
	check(str(peer.frames[0].shift) == "false" and str(peer.frames[0].ctrl) == "false" and str(peer.frames[0].alt) == "true", "preserves alt modifier")

	# Release event is consumed without sending a second frame.
	wheel.pressed = false
	check(desk.handle(wheel) and peer.frames.size() == 1, "wheel release does not duplicate terminal.wheel")
	wheel.pressed = true
	wheel.alt_pressed = false

	# F11 uses the requested pitch on its first paint, without waiting for the wire debounce.
	_open_fullscreen()
	var area := desk.screen.content_area()
	var wanted := desk.screen.desired_grid(session.comfort.number("terminal_font_size"))
	var wanted_cw := minf(area.x / (wanted.x + 2), area.y / (wanted.y * 2))
	check(is_equal_approx(desk.screen.cell_width, wanted_cw), "F11 uses the requested pitch before sending resize")
	var f11_top := desk.screen.window.position.y
	wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel.position = Vector2(960, 500)
	var f11_cell := desk.screen.cell_at(wheel.position)
	desk.handle(wheel)
	check(desk.screen.window.position.y == f11_top and peer.frames.size() == 2, "F11 wheel forwards without panning")
	check(str(peer.frames[1].delta) == "-1" and str(peer.frames[1].col) == str(f11_cell.x) and str(peer.frames[1].row) == str(f11_cell.y),
		"F11 wheel sends delta=-1 and fullscreen cell coordinates")

	# Ctrl+wheel still zooms locally without sending terminal.wheel.
	var cw_before := desk.screen.cell_width
	_ctrl_wheel(true)
	check(desk.screen.cell_width > cw_before and peer.frames.size() == 2, "Ctrl+wheel stays local zoom")
	_ctrl_wheel(false)
	_key(KEY_F11)

	# Row patch switches to alternate_screen without mouse_tracking -> delta = ±3.
	view.receive({"type":"desk.terminal.rows", "seq":2, "rows":[], "mouse":false, "alternate":true,
		"cursor":{"visible":true, "x":0, "y":119}})
	check(not view.mouse_tracking and view.alternate_screen, "row patch updates mode flags")
	peer.frames.clear()
	top_before = panel.window.position.y
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.position = panel.target_rect().get_center()
	desk.handle(wheel)
	check(panel.window.position.y == top_before and peer.frames.size() == 1 and str(peer.frames[0].delta) == "3",
		"alternate screen without mouse tracking forwards delta=3")

	# Leaving both modes returns to local crop-pan + scrollback.
	view.receive({"type":"desk.terminal.rows", "seq":3, "rows":[], "mouse":false, "alternate":false,
		"cursor":{"visible":true, "x":0, "y":119}})
	peer.frames.clear()
	desk.handle(wheel)
	check(panel.window.position.y == top_before - 3 and peer.frames.is_empty(),
		"normal screen returns to local crop-pan")

	# Clearing view resets mode flags.
	view.receive({"type":"desk.terminal.rows", "seq":4, "rows":[], "mouse":true, "alternate":true,
		"cursor":{"visible":true, "x":0, "y":119}})
	view.clear()
	check(not view.mouse_tracking and not view.alternate_screen, "clear resets mode flags")
	session.free()


func test_seated_resize_signals_on_ready_font_change_and_viewport_resize() -> void:
	var cfg_path := "user://desk-resize-%d.cfg" % Time.get_ticks_usec()
	_seat()
	session.comfort._path = cfg_path
	var panel := desk.seated_panel
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = Vector2(1920, 1080)
	session.comfort.change("terminal_font_size", 16)
	peer.frames.clear()

	# Opening seated panel and beginning sends terminal.resize immediately behind terminal.begin
	# so companion queues pendingResize before grant() completes.
	desk.open_seated(true)
	panel.advance(0.2)
	desk.begin()
	var expected_16 := panel.desired_grid(16)
	check(peer.frames.size() == 2 and str(peer.frames[0].type) == "terminal.begin"
		and str(peer.frames[1].type) == "terminal.resize",
		"begin sends terminal.resize immediately behind terminal.begin: %s" % [peer.frames])
	for frame: Dictionary in peer.frames:
		check(str(frame.agent_key) == "a" and str(frame.get("cols")) == str(expected_16.x)
			and str(frame.get("rows")) == str(expected_16.y),
			"begin and immediate resize match 16px target grid: %s" % frame)

	# Becoming ready deduplicates unchanged resize without sending a duplicate frame.
	_ready_input("resize-lease")
	check(peer.frames.size() == 2, "ready deduplicates already-sent terminal.resize")

	# Changing terminal_font_size while seated & ready sends updated terminal.resize immediately.
	peer.frames.clear()
	session.comfort.change("terminal_font_size", 24)
	var expected_24 := panel.desired_grid(24)
	check(peer.frames.size() == 1 and str(peer.frames[0].type) == "terminal.resize", "font size change sends terminal.resize")
	check(str(peer.frames[0].cols) == str(expected_24.x) and str(peer.frames[0].rows) == str(expected_24.y),
		"font size 24 resize matches target grid: %s" % peer.frames[0])

	# Unrelated comfort changes do not send terminal.resize.
	peer.frames.clear()
	session.comfort.change("fov", 90)
	check(peer.frames.is_empty(), "unrelated comfort change sends no resize")

	# Continuous viewport drags are debounced and deduplicated to one resize for the latest size.
	panel.size = Vector2(1600, 900)
	panel.size = Vector2(1280, 720)
	check(peer.frames.is_empty() and not desk._resize_timer.is_stopped(), "panel drag debounces resize")
	desk._resize_timer.timeout.emit()
	var expected_720 := panel.desired_grid(24)
	check(peer.frames.size() == 1 and str(peer.frames[0].type) == "terminal.resize", "debounce emits single terminal.resize")
	check(str(peer.frames[0].cols) == str(expected_720.x) and str(peer.frames[0].rows) == str(expected_720.y),
		"debounced resize uses latest 720p grid: %s" % peer.frames[0])

	# Identical target size is deduplicated.
	peer.frames.clear()
	panel.size = Vector2(1281, 720)
	desk._resize_timer.timeout.emit()
	check(peer.frames.is_empty(), "identical target grid is deduplicated")

	# Standing up clears last sent size so re-sitting sends resize immediately again,
	# and a panel resize during handshake before ready sends the updated target once ready arrives.
	desk.fold_seated(true)
	panel.close()
	peer.frames.clear()
	desk.open_seated(true)
	panel.advance(0.2)
	desk.begin()
	check(peer.frames.size() == 2 and str(peer.frames[0].type) == "terminal.begin"
		and str(peer.frames[1].type) == "terminal.resize", "re-sit sends fresh terminal.resize immediately")
	# Relayed hosts can take > 1.5 s for observe + verify before terminal.state grants resize;
	# seated_panel must stay held across the handshake and get a fresh post-dispatch hold once ready arrives.
	_dense_grid(200, 120, 1)
	panel.advance(2.2)
	check(panel.is_awaiting_resize(), "seated panel keeps narrow grid held while terminal.state grant is pending")
	panel.size = Vector2(1920, 1080)
	_ready_input("resize-lease-2")
	var expected_1080 := panel.desired_grid(24)
	check(peer.frames.size() == 3 and str(peer.frames[2].type) == "terminal.resize"
		and str(peer.frames[2].cols) == str(expected_1080.x) and str(peer.frames[2].rows) == str(expected_1080.y),
		"ready re-checks and sends updated size if panel changed during handshake: %s" % [peer.frames])
	panel.advance(1.0)
	check(panel.is_awaiting_resize(), "grant starts fresh post-dispatch hold for resize roundtrip")
	_dense_grid(expected_1080.x, expected_1080.y, 2)
	check(not panel.is_awaiting_resize(), "matching resized grid reveals immediately after grant")

	# Starting with an already-matching grid still keeps the grant pending so a viewport
	# resize before terminal.state re-arms the hold until the host redraws at the new size.
	desk.fold_seated(true)
	panel.close()
	peer.frames.clear()
	desk.open_seated(true)
	panel.advance(0.2)
	desk.begin()
	_dense_grid(expected_1080.x, expected_1080.y, 3)
	check(not panel.is_awaiting_resize(), "already-matching grid is visible immediately while awaiting grant")
	panel.advance(2.5)
	panel.size = Vector2(1280, 720)
	check(panel.is_awaiting_resize(), "viewport resize before grant re-arms hold from matching grid")
	_ready_input("resize-lease-3")
	check(str(peer.frames.back().type) == "terminal.resize"
		and str(peer.frames.back().cols) == str(expected_720.x)
		and str(peer.frames.back().rows) == str(expected_720.y),
		"ready dispatches resized target after matching-grid viewport change: %s" % [peer.frames])
	panel.advance(1.0)
	check(panel.is_awaiting_resize(), "re-armed hold receives fresh post-dispatch window on grant")
	_dense_grid(expected_720.x, expected_720.y, 4)
	check(not panel.is_awaiting_resize(), "re-armed hold clears when resized grid arrives")
	session.free()
	DirAccess.remove_absolute(cfg_path)


func test_seated_resize_allows_helpers_and_blocks_observe_only_or_non_drivable() -> void:
	var cfg_path := "user://desk-resize-ro-%d.cfg" % Time.get_ticks_usec()
	# Observe-only (not seated with grant): never sends terminal.resize.
	_seat()
	session.comfort._path = cfg_path
	var panel := desk.seated_panel
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = Vector2(1920, 1080)
	desk.open_seated(true)
	panel.advance(0.2)
	peer.frames.clear()
	session.comfort.change("terminal_font_size", 22)
	panel.size = Vector2(1280, 720)
	desk._resize_timer.timeout.emit()
	check(peer.frames.is_empty(), "observe-only panel never sends terminal.resize")
	session.free()

	# Helper pane uses the canonical interactive and resize path, matching conductor font size.
	peer = Peer.new()
	session = SessionState.new()
	desk = Desk.new()
	row = {"machineId":"m", "terminalId":"t", "paneId":"p", "agentKind":"pi", "freshness":"live",
		"helper":true, "parentKey":"lead", "target":{"binding":"one"}, "capabilities":{"send":true, "dictate":true, "speak":true}}
	_seat()
	session.comfort._path = cfg_path
	panel = desk.seated_panel
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = Vector2(1920, 1080)
	desk.open_seated(true)
	panel.advance(0.2)
	peer.frames.clear()
	desk.begin()
	var helper_expected := panel.desired_grid(session.comfort.number("terminal_font_size"))
	check(peer.frames.size() == 2 and str(peer.frames[0].type) == "terminal.begin"
		and str(peer.frames[1].type) == "terminal.resize"
		and str(peer.frames[1].cols) == str(helper_expected.x)
		and str(peer.frames[1].rows) == str(helper_expected.y),
		"helper pane sends canonical terminal.begin and terminal.resize: %s" % [peer.frames])
	session.free()

	# Non-drivable machine: never sends terminal.resize.
	peer = Peer.new()
	session = SessionState.new()
	desk = Desk.new()
	row = {"machineId":"m", "terminalId":"t", "paneId":"p", "agentKind":"pi", "freshness":"live",
		"target":{"binding":"one"}, "capabilities":{"send":true, "dictate":true, "speak":true}}
	_seat()
	session.comfort._path = cfg_path
	session.mirror.apply({"type":"world.snapshot", "rev":2, "agents":{"a":row}, "machines":{"m":{"drive":false}}})
	panel = desk.seated_panel
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = Vector2(1920, 1080)
	desk.open_seated(true)
	panel.advance(0.2)
	peer.frames.clear()
	desk.begin()
	session.comfort.change("terminal_font_size", 20)
	panel.size = Vector2(1280, 720)
	desk._resize_timer.timeout.emit()
	check(peer.frames.is_empty(), "non-drivable machine never sends terminal.resize")
	session.free()
	DirAccess.remove_absolute(cfg_path)


func _link_cell_point(overlay: Fullscreen, area: Rect2, cell: Vector2i) -> Vector2:
	var view := session.terminal_view
	var win: Rect2i = overlay.window
	var cells := Fullscreen.crop_cells(view, overlay._overlay, overlay.cell_width, area)
	return cells.position + Vector2(cell.x - win.position.x + 0.5, cell.y - win.position.y + 0.5) * cells.size


func test_desk_links_open_on_plain_click_in_seated_and_fullscreen_and_margin_still_stands() -> void:
	_seat()
	var view := session.terminal_view
	var rows_runs: Array = []
	var rows_links: Array = []
	rows_runs.resize(40)
	rows_links.resize(40)
	rows_runs.fill([])
	rows_links.fill([])
	rows_runs[10] = [[10, "https://ovis.example/doc"]]
	rows_links[10] = [[10, 34, "https://ovis.example/doc"]]
	view.receive({"v":1, "type":"desk.terminal.grid", "seq":1, "cols":100, "rows":40,
		"runs":rows_runs, "links":rows_links, "cursor":{"visible":false}})

	var panel := desk.seated_panel
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = Vector2(1920, 1080)
	desk.open_seated(true)
	panel.advance(0.2)
	peer.frames.clear()

	var opened: Array[String] = []
	var stands: Array[int] = [0]
	panel.open_url = func(url: String) -> void: opened.append(url)
	desk.screen.open_url = func(url: String) -> void: opened.append(url)
	desk.stand_requested.connect(func() -> void: stands[0] += 1)

	# Plain left-click on a link in seated panel (unowned/read-only) opens URL without beginning or standing.
	var inner := panel._inner_rect(panel.target_rect())
	var link_pt := _link_cell_point(panel, inner, Vector2i(15, 10))
	var motion := InputEventMouseMotion.new()
	motion.position = link_pt
	check(not desk.handle(motion) and str(panel._hovered_link.get("url", "")) == "https://ovis.example/doc",
		"seated motion tracks link hover")
	var click := InputEventMouseButton.new()
	click.pressed = true
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = link_pt
	check(desk.handle(click) and opened.is_empty(), "seated link press waits for release")
	click.pressed = false
	check(desk.handle(click) and opened == ["https://ovis.example/doc"],
		"seated plain left-click opens link and consumes event")
	click.pressed = true
	check(stands[0] == 0 and peer.frames.is_empty(),
		"link click does not stand up or trigger terminal.begin")

	# Clicking outside seated panel still stands up.
	click.position = Vector2(4, 4)
	check(desk.handle(click) and stands[0] == 1, "outside click still emits stand_requested")

	# Fullscreen overlay tracks hover on motion, opens link on plain left-click, and clears hover on focus loss.
	_open_fullscreen()
	var farea := Rect2(Vector2.ZERO, desk.screen.size - Vector2(0, desk.screen._footer))
	var fpt := _link_cell_point(desk.screen, farea, Vector2i(15, 10))
	motion.position = fpt
	check(not desk.handle(motion) and str(desk.screen._hovered_link.get("url", "")) == "https://ovis.example/doc",
		"fullscreen motion tracks link hover")
	click.position = fpt
	check(desk.handle(click) and opened.size() == 1, "fullscreen link press waits for release")
	click.pressed = false
	check(desk.handle(click) and opened.size() == 2 and opened[1] == "https://ovis.example/doc",
		"fullscreen plain left-click opens link and consumes event")

	session.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	check(desk.screen.visible and desk.screen._hovered_link.is_empty() and not desk.screen._cursor_is_hand,
		"focus loss clears fullscreen hover and cursor")
	check(panel._hovered_link.is_empty() and not panel._cursor_is_hand,
		"focus loss clears seated hover and cursor")
	session.free()


func test_a_file_link_asks_for_its_file_and_never_reaches_the_system() -> void:
	_seat()
	desk.begin()
	var runs := []
	var links := []
	runs.resize(40)
	links.resize(40)
	runs.fill([])
	links.fill([])
	links[10] = [[10, 30, "/tmp/dusk.png", "file"]]
	session.terminal_view.receive({"v":1, "type":"desk.terminal.grid", "seq":1, "cols":100, "rows":40, "runs":runs, "links":links,
		"cursor":{"visible":false}})
	var panel := desk.seated_panel
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = Vector2(1920, 1080)
	desk.open_seated(true)
	panel.advance(SeatedPanel.RESIZE_HANDSHAKE_HOLD_SECONDS)
	var opened: Array[String] = []
	var asked: Array[String] = []
	for surface: Fullscreen in [panel, desk.screen]:
		surface.open_url = func(url: String) -> void: opened.append(url)
	desk.file_requested.connect(func(path: String, _line: int) -> void: asked.append(path))
	for full: bool in [false, true]:
		if full:
			_open_fullscreen()
		var surface: Fullscreen = desk.screen if full else panel
		var area := Rect2(Vector2.ZERO, surface.size - Vector2(0, surface._footer)) if full else panel._inner_rect(panel.target_rect())
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.position = _link_cell_point(surface, area, Vector2i(15, 10))
		var motion := InputEventMouseMotion.new()
		motion.position = click.position
		desk.handle(motion)
		click.pressed = true
		check(surface._cursor_is_hand and desk.handle(click) and asked.size() == int(full), "hover and press only point at the file")
		click.pressed = false
		check(desk.handle(click) and asked.size() == 1 + int(full) and asked[-1] == "/tmp/dusk.png", "a click asks for the file")
	check(opened.is_empty(), "no path reaches the system: %s" % [opened])
	session.free()
