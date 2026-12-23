extends "res://tests/case.gd"

const Usage = preload("res://core/interaction/usage.gd")
const UsageStrip = preload("res://core/interaction/usage_strip.gd")
const Palette = preload("res://core/interaction/agent_palette.gd")
const Seating = preload("res://core/presentation/seating.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const HOUR := 3600000

class Peer extends "res://tests/interaction/speech-interrupt.gd".Peer:
	# The shared one leaves usage reads out.
	func send(frame: Dictionary) -> void:
		frames.append(frame)


var tree := Engine.get_main_loop() as SceneTree
var peer := Peer.new()
var usage: Usage
var palette: Palette


func _connect() -> void:
	usage = Usage.new()
	palette = Palette.new()
	tree.root.add_child(usage)
	tree.root.add_child(palette)
	palette.strip.usage = usage
	usage.setup(peer)
	peer.state = Peer.State.READY
	_host("connected")


func _host(state: String) -> void:
	peer.receive({"v":1, "type":"link.state", "state":state})


func _done() -> void:
	palette.free()
	usage.free()


func _reply(plans: Array, error := "") -> void:
	var frame := {"v":1, "type":"usage.report", "id":peer.frames[-1].id, "plans":plans}
	if error:
		frame.error = error
	peer.receive(frame)


func _limit(used: float, extra := {}) -> Dictionary:
	return {"kind":"week", "used_percent":used, "resets_in_ms":72 * HOUR}.merged(extra, true)


func _plan(provider: String, used: float, extra := {}) -> Dictionary:
	return {"provider":provider, "age_ms":0, "windows":[_limit(used)]}.merged(extra, true)


func _six() -> Array:
	return ["kimi", "claude", "codex", "grok", "cursor", "copilot"].map(func(id: String) -> Dictionary: return _plan(id, 10))


func _first() -> UsageStrip.Cell:
	return palette.strip.cells()[0]


func _open(height := 1080.0, agents := 0) -> void:
	var roster := {}
	var machines := {"m":{"state":"connected", "name":"Sky"}}
	for i in agents:
		roster["a%d" % i] = {"machineId":"m", "workspaceId":"w", "workspaceLabel":"Garden", "label":"Agent %d" % i,
			"agentKind":"pi", "attention":"idle", "freshness":"live"}
	var seats := Seating.new()
	seats.reconcile(roster, "", Vector2i.ZERO, machines)
	var floors: Array[Palette.Floor] = []
	for i in seats.floor_count:
		floors.append(Palette.Floor.new("Sky", PackedStringArray(["", "", ""])))
	palette._shade.set_anchors_preset(Control.PRESET_TOP_LEFT)
	palette._shade.size = Vector2(height * 16 / 9, height)
	usage.refresh()
	palette.open(roster, seats, floors, false, true)


func _names() -> Array:
	return palette.strip.cells().map(func(cell: UsageStrip.Cell) -> String: return cell.name)


func _caption(cell: UsageStrip.Cell, width := 190.0) -> String:
	return UsageStrip.caption(cell, width)


func test_reads_on_connect_then_only_when_opened_after_a_minute() -> void:
	_connect()
	check(peer.frames.size() == 1 and str(peer.frames[0].type) == "usage.read" and str(peer.frames[0].v) == "1", "reads once when connected")
	usage.refresh()
	check(peer.frames.size() == 1, "one read in flight")
	_reply([_plan("claude", 10)])
	usage.refresh()
	check(usage.current and peer.frames.size() == 1, "a fresh report is reused")
	usage._received_at -= 61
	usage.refresh()
	check(peer.frames.size() == 2 and str(peer.frames[0].id) != str(peer.frames[1].id), "an old report is read again under a new id")
	check(usage.plans.size() == 1 and usage.current, "the last report stays up meanwhile")
	peer.receive({"v":1, "type":"usage.report", "id":"other", "plans":[]})
	check(usage.plans.size() == 1, "another request's reply is ignored")
	_done()


func test_lost_reply_does_not_block_later_reads() -> void:
	_connect()
	_open()
	check(palette.strip.message() == "Reading usage", "first read is announced")
	usage._reply.timeout.emit()
	check(palette.strip.message() == "Usage unavailable", "a lost reply ends the wait")
	usage.refresh()
	check(peer.frames.size() == 2, "the next opening reads again")
	_reply([_plan("claude", 10)])
	check(usage.current and usage.plans.size() == 1, "and its reply is used")
	_done()


func test_link_loss_dims_numbers_until_the_next_report() -> void:
	_connect()
	_reply([_plan("claude", 92)])
	_open()
	check(not _first().old, "a live report is not dimmed")
	peer.state = Peer.State.RECONNECTING
	check(_first().old and _first().used == 92.0, "the last numbers stay, dimmed")
	usage.refresh()
	check(peer.frames.size() == 1, "nothing is sent without a link")
	peer.state = Peer.State.READY
	check(peer.frames.size() == 2 and _first().old, "a restarted link reads again at once")
	_reply([], "unavailable")
	check(_first().old, "numbers from before a failed read stay dimmed")
	_host("reconnecting")
	_host("connected")
	_reply([_plan("claude", 5)])
	check(not _first().old and _first().used == 5.0, "a new report brightens them")
	_done()


func _used(windows: Array, elapsed: int) -> float:
	return UsageStrip.tightest(windows, elapsed).used


func test_tightest_limit_and_restarted_windows() -> void:
	var windows := [_limit(40, {"kind":"session"}), _limit(72, {"scope":"Sonnet"}), _limit(72), _limit(99, {"resets_in_ms":HOUR})]
	check(is_equal_approx(_used(windows, 0), 99), "highest percent wins")
	var tied := UsageStrip.tightest(windows, HOUR)
	check(is_equal_approx(_used(windows, HOUR), 72) and not tied.has("scope"), "a restarted limit gives way, and plan-wide wins a tie")
	_connect()
	_reply([_plan("claude", 0, {"windows":[_limit(88, {"kind":"session", "resets_in_ms":1000})]}),
		_plan("codex", 0, {"windows":[_limit(81.4, {"scope":"Spark"})]})])
	palette.strip.shown = 1
	usage._received_at -= 2
	var cells := palette.strip.cells()
	check(cells[0].percent == "—" and _caption(cells[0]) == "Session · restarted" and cells[0].used < 0, "the old percent is gone after a restart")
	check(cells[1].percent == "81%" and _caption(cells[1]) == "Week · Spark · resets in 3d", "a scoped limit names its scope")
	_done()


func test_thresholds_follow_the_shown_percent() -> void:
	for pair: Array in [[0, UiTheme.MUTED], [64, UiTheme.MUTED], [65, UiTheme.BRASS], [79, UiTheme.BRASS],
		[80, UiTheme.DANGER_BORDER], [100, UiTheme.DANGER_BORDER]]:
		var used: float = pair[0]
		var color: Color = pair[1]
		check(UsageStrip.fill(used) == color, "fill at %d percent" % used)


func test_countdown_uses_one_short_unit() -> void:
	for pair: Array in [[1, "1m"], [59 * 60000, "59m"], [HOUR, "1h"], [30 * HOUR, "30h"], [72 * HOUR, "3d"]]:
		var ms: int = pair[0]
		check(UsageStrip.span(ms) == str(pair[1]), "%d ms reads %s" % [ms, pair[1]])


func test_accounts_are_told_apart_and_order_ignores_percent() -> void:
	_connect()
	_reply([_plan("kimi", 90), _plan("codex", 1), _plan("claude", 20, {"plan":"max"}), _plan("claude", 30, {"plan":"pro"}),
		_plan("claude", 40, {"plan":"max"}), _plan("grok", 0, {"windows":[]})])
	palette.strip.shown = 2
	check(_names() == ["Claude · Max 1", "Claude · Pro", "Claude · Max 2", "Codex", "Kimi"],
		"provider order, plan names, then numbers; a plan without limits is left out: %s" % [_names()])
	_reply_again([_plan("copilot", 1, {"plan":"pro"}), _plan("antigravity", 2), _plan("antigravity", 3)])
	check(_names() == ["Antigravity 1", "Antigravity 2", "Copilot"], "one account needs no plan name")
	_done()


func _reply_again(plans: Array) -> void:
	usage._received_at -= 61
	usage.refresh()
	_reply(plans)


func test_more_than_six_keeps_the_ones_nearest_their_limit() -> void:
	_connect()
	var plans := _six() + [_plan("devin", 95), _plan("opencode", 0, {"windows":[], "problem":"expired"})]
	_reply(plans)
	palette.strip.shown = 2
	check(_names() == ["Claude", "Codex", "Copilot", "Cursor", "Grok", "Devin"], "a tie keeps the first in order: %s" % [_names()])
	palette.strip.shown = 1
	check(_names() == ["Claude", "Codex", "Devin"], "one row keeps three")
	check(UsageStrip.columns(4, 2) == [2, 2] and UsageStrip.columns(5, 2) == [3, 2] and UsageStrip.columns(3, 2) == [3]
		and UsageStrip.columns(1, 1) == [1] and UsageStrip.columns(6, 2) == [3, 3], "short rows spread across the strip")
	_done()


func test_problems_replace_or_dim_the_numbers() -> void:
	_connect()
	_reply([_plan("claude", 91, {"problem":"expired"}), _plan("codex", 50, {"problem":"failed", "age_ms":3 * HOUR}),
		_plan("grok", 0, {"windows":[], "problem":"locked", "age_ms":0})])
	palette.strip.shown = 1
	var cells := palette.strip.cells()
	check(cells[0].old and _caption(cells[0]) == "Sign in again", "an expired sign-in asks for a new one")
	check(cells[1].old and cells[1].percent == "50%" and _caption(cells[1]) == "Week · read 3h ago", "an old reading says its age")
	check(cells[2].percent == "—" and _caption(cells[2]) == "Usage unavailable", "no reading at all says so")
	_done()


func test_row_count_is_fixed_while_open() -> void:
	_connect()
	_open()
	var plate := Rect2(palette._plate.position, palette._plate.size)
	var search := Rect2(palette.search.position, palette.search.size)
	var list := Rect2(palette._list.position, palette._list.size)
	check(palette.strip.visible and palette.strip.rows == 1 and palette.strip.message() == "Reading usage", "a pending first read holds one row")
	_reply(_six())
	palette.update({}, Seating.new(), [], false)
	check(Rect2(palette._list.position, palette._list.size) == list and palette.strip.cells().size() == 3, "late plans fill the row they were given")
	palette.close()
	_open()
	check(palette.strip.rows == 2 and palette._list.position.y > list.position.y, "the next opening makes room")
	check(Rect2(palette._plate.position, palette._plate.size) == plate and Rect2(palette.search.position, palette.search.size) == search,
		"plate and search box never move")
	_reply_again([])
	palette.update({}, Seating.new(), [], false)
	check(palette.strip.rows == 2 and palette.strip.message() == "No subscription limits", "rows stay when plans go away")
	palette.close()
	_open()
	check(not palette.strip.visible and palette._list.position.y == Palette.HEAD, "no subscriptions, no strip")
	palette.close()
	usage._received_at -= 61
	_open()
	check(usage.waiting and not palette.strip.visible, "checking again for subscriptions holds no row")
	_done()


func test_failed_first_read_leaves_the_next_opening_without_a_strip() -> void:
	_connect()
	_open()
	_reply([], "denied")
	check(palette.strip.visible and palette.strip.message() == "Usage unavailable", "the waiting row reports the failure")
	palette.close()
	_open()
	check(not palette.strip.visible and peer.frames.size() == 2, "the next opening has no strip but tries again")
	_done()


func test_list_input_with_the_strip() -> void:
	_connect()
	_reply(_six())
	_open(1080, 12)
	var chosen: Array[String] = []
	palette.chosen.connect(func(key: String) -> void: chosen.append(key))
	var before := palette.selected
	var move := InputEventMouseMotion.new()
	move.position = palette.strip.get_global_transform_with_canvas() * (palette.strip.size / 2)
	check(palette.handle(move) and palette.selected == before, "pointing at the strip selects nothing")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = move.position
	check(palette.handle(click) and palette.visible and chosen.is_empty(), "clicking the strip does nothing")
	check(palette.strip.focus_mode == Control.FOCUS_NONE and palette.strip.mouse_filter == Control.MOUSE_FILTER_IGNORE, "no focus stop")
	var second: String = palette.rows[2].key
	move.position = palette._list.get_global_transform_with_canvas() * Vector2(40, Palette.GROUP + Palette.ROW * 1.5)
	palette.handle(move)
	check(palette.selected == second, "rows are hit where they are drawn")
	palette.selected = palette.rows[-1].key
	palette._reveal()
	check(palette._scroll + int(palette._list.size.y) == palette._top(palette.rows.size()), "the last row scrolls fully into view")
	click.position = palette._list.get_global_transform_with_canvas() * (palette._list.size - Vector2(40, 10))
	palette.handle(click)
	check(chosen == [str(palette.rows[-1].key)], "the scrolled last row is clickable")
	_done()


func test_short_screens_keep_three_agent_rows() -> void:
	_connect()
	_reply(_six())
	var seen := {}
	for height in range(260, 1100, 10):
		_open(height, 8)
		var shown := int(palette.strip.size.y / UsageStrip.ROW) if palette.strip.visible else 0
		seen[shown] = true
		check(shown == 0 or palette._list.size.y >= Palette.GROUP + Palette.ROW * 3, "three agent rows remain at %d" % height)
		check(palette.strip.cells().size() == shown * UsageStrip.COLUMNS, "only meters with room are drawn at %d" % height)
		check(palette._list.position.y + palette._list.size.y + Palette.FOOT == palette._plate.size.y, "list ends at the footer at %d" % height)
		palette.close()
	check(seen.has_all([0, 1, 2]), "two rows give way to one, then none")
	_done()


func test_text_fits_narrow_cells() -> void:
	var cell := UsageStrip.Cell.new()
	cell.name = "Antigravity · Enterprise 2"
	cell.percent = "100%"
	cell.used = 100
	cell.window = _limit(100, {"scope":"GPT-5.3-Codex-Spark-Preview", "left":72 * HOUR})
	var font := ThemeDB.fallback_font
	for width: float in [60, 104, 150, 188, 290, 588]:
		var title := UsageStrip.title(cell, width)
		check(font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, UsageStrip.TITLE).x
			+ font.get_string_size("100%", HORIZONTAL_ALIGNMENT_LEFT, -1, UsageStrip.TITLE).x < width, "name clears the percent at %d" % width)
		check(font.get_string_size(_caption(cell, width), HORIZONTAL_ALIGNMENT_LEFT, -1, UsageStrip.NOTE).x <= width, "caption fits %d" % width)
	check(UsageStrip.title(cell, 588) == cell.name, "a wide cell shows the whole name")
