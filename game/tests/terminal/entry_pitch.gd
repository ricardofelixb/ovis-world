extends SceneTree

# Run with a graphical renderer at 1920×1080. Set DESK_SHOTS to save the sampled frames.
const SessionState = preload("res://core/session.gd")
const Desk = preload("res://core/terminal/desk_input.gd")
const OLD := Vector2i(80, 24)
const TARGET := Vector2i(195, 53)
const EXPECTED_PITCH := 9.040609
const MARKER := "WWWWWWWWWWWWWWW"

class MockLink extends "res://core/link/link.gd":
	var requested := Vector2i.ZERO
	func send(frame: Dictionary) -> void:
		if frame.type == "terminal.resize":
			var cols: int = frame.cols
			var rows: int = frame.rows
			requested = Vector2i(cols, rows)

var _session: SessionState
var _desk: Desk
var _link := MockLink.new()
var _start := 0
var _seq := 0
var _ok := true
var _shots := OS.get_environment("DESK_SHOTS")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_session = root.get_node("Session") as SessionState
	_session.link = _link
	_link.received.connect(_session._terminal_frame)
	_session.comfort = preload("res://core/settings/comfort.gd").new("user://entry-pitch-test.cfg")
	# Compatibility can leave the backing texture's alpha undefined with CLEAR_MODE_NEVER.
	_session.terminal_view.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	_link.state = MockLink.State.READY
	_session.mirror.apply({"type":"world.snapshot", "rev":1, "machines":{"m":{"drive":true}},
		"agents":{"a":{"machineId":"m", "terminalId":"t", "paneId":"p", "agentKind":"pi",
			"freshness":"live", "target":{"binding":"one"}}}})
	_desk = Desk.new()
	_session.add_child(_desk)
	_desk.setup(_session)
	var panel := _desk.seated_panel
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = Vector2(1920, 1080)
	await RenderingServer.frame_post_draw
	if root.size != Vector2i(1920, 1080):
		printerr("Expected a 1920×1080 capture, got ", root.size)
		quit(1)
		return

	for entry: String in ["repeat-1", "repeat-2"]:
		_begin()
		_grid(OLD)
		await _sample(entry + "-first-old", false, false)
		await _until(2100)
		await _sample(entry + "-still-old", false, true)
		await _until(2250)
		_grid(TARGET)
		await _sample(entry + "-target", true, true)

	_begin()
	await _until(2100)
	_grid(OLD)
	await _sample("delayed-first-old", false, true)
	await _until(2300)
	_grid(TARGET)
	await _sample("delayed-target", true, true)

	_begin()
	_grid(TARGET)
	await _sample("target-first", true, true)
	await _until(250)
	_grid(OLD)
	await _sample("target-then-old", false, true)
	await _until(450)
	_grid(TARGET)
	await _sample("target-again", true, true)
	_session.depart()
	quit(0 if _ok else 1)


func _begin() -> void:
	_session.depart()
	_link.requested = Vector2i.ZERO
	_session.focus("a")
	_desk.open_seated(true)
	_desk.begin()
	_link.receive({"v":1, "type":"terminal.state", "agent_key":"a", "input_id":"entry-%d" % _seq, "ready":true, "message":""})
	_desk.seated_panel.advance(0.07) # Isolate resize from the opening animation.
	_start = Time.get_ticks_msec()
	_ok = _link.requested == TARGET and _ok


func _until(ms: int) -> void:
	while Time.get_ticks_msec() - _start < ms:
		await process_frame


func _grid(grid: Vector2i) -> void:
	_seq += 1
	var runs: Array = []
	runs.resize(grid.y)
	runs.fill([])
	runs[3] = [[2, MARKER, 0x00ffff if grid == TARGET else 0xff00ff]]
	_link.receive({"v":1, "type":"desk.terminal.grid", "agent_key":"a", "seq":_seq,
		"cols":grid.x, "rows":grid.y, "runs":runs, "cursor":{"visible":false, "x":0, "y":0}})


func _sample(label: String, cyan: bool, visible_expected: bool) -> void:
	await RenderingServer.frame_post_draw
	var ms := Time.get_ticks_msec() - _start
	var image := root.get_texture().get_image()
	var lo := Vector2i(image.get_width(), image.get_height())
	var hi := Vector2i(-1, -1)
	for y in 600:
		for x in image.get_width():
			var pixel := image.get_pixel(x, y)
			var hot := pixel.g if cyan else pixel.r
			var cold := pixel.r if cyan else pixel.g
			if hot > 0.4 and pixel.b > 0.4 and cold < minf(hot, pixel.b) * 0.6:
				lo = lo.min(Vector2i(x, y))
				hi = hi.max(Vector2i(x, y))
	var bounds := (hi - lo + Vector2i.ONE).max(Vector2i.ZERO)
	var pitch := _desk.seated_panel.cell_width
	print("%s %dms: %.3f px, marker %s (visible_expected=%s)" % [label, ms, pitch, bounds, visible_expected])
	if visible_expected:
		_ok = _ok and is_equal_approx(pitch, EXPECTED_PITCH) and absi(bounds.x - 145) <= 2
	else:
		_ok = _ok and is_equal_approx(pitch, EXPECTED_PITCH) and bounds == Vector2i.ZERO
	if not _shots.is_empty():
		_ok = image.save_png(_shots.path_join(label + ".png")) == OK and _ok
