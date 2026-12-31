extends "res://tests/case.gd"

const Binder = preload("res://core/presentation/desk_binder.gd")
const SessionState = preload("res://core/session.gd")
const Meridian = preload("res://worlds/meridian/meridian.tscn")
const Idle = preload("res://worlds/shared/idle_screen.gd")
const Notice = preload("res://core/interaction/lead_notice.gd")
const Updates = preload("res://core/interaction/lead_updates.gd")
const MACHINE := {"state":"connected", "freshness":"live", "drive":true}


class Peer extends "res://core/link/link.gd":
	var frames: Array[Dictionary] = []
	func send(frame: Dictionary) -> void:
		if frame.type == "prs.watch":
			return # The room's own board, not a player action.
		frames.append(frame)
	func deliver(frame: Dictionary) -> void:
		var parsed: Dictionary = JSON.parse_string(JSON.stringify(frame))
		receive(parsed)


func _lead(n: int) -> Dictionary:
	return {"key":"conv:pc:%d" % n, "machineId":"pc", "workspaceId":"garden", "workspaceLabel":"Garden",
		"paneId":"pane%d" % n, "terminalId":"terminal%d" % n, "agentKind":"codex", "freshness":"live", "previewStamp":"stamp%d" % n,
		"attention":"working", "changedAt":1_700_000_000_000 + n, "target":{"binding":"b%d" % n},
		"plan":{"done":1, "total":3, "current":"Plan step %d" % n}, "capabilities":{"reply_final":true}}


func _reads(peer: Peer) -> Array[Dictionary]:
	var reads := peer.frames.filter(func(f: Dictionary) -> bool: return f.get("type") == "desk.preview.read")
	peer.frames.clear()
	return reads


func _reply(peer: Peer, request: Dictionary, text: String, command := "", conversation := "", final := false, prompt := "", work := {}) -> void:
	var frame := {"v":1, "type":"desk.preview", "id":request.id, "agent_key":request.agent_key,
		"text":text, "command":command}
	if prompt:
		frame.prompt = prompt
	if final:
		frame.final = true
	if conversation:
		frame.conversation = conversation.repeat(64)
	if work:
		frame.work = work
	peer.deliver(frame)


func _setup() -> Array:
	var session := SessionState.new()
	var peer := Peer.new()
	session.link = peer
	session.mirror = peer.mirror
	var room := Meridian.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(room)
	room.add_child(session)
	peer.state = SessionState.Link.State.READY
	peer.host_state = "connected"
	var binder := Binder.new()
	room.add_child(binder)
	binder.mount(session, room, "")
	return [session, peer, binder, room]


func _snapshot(peer: Peer, agents: Dictionary, machines := {"pc":MACHINE}) -> void:
	peer.deliver({"v":1, "type":"world.snapshot", "rev":peer.mirror.rev + 1, "agents":agents, "machines":machines})


func _activity(peer: Peer, key: String) -> void:
	if peer.mirror.agents.has(key):
		_patch(peer, key, {"contextPercent": (peer.mirror.rev % 100)})


func _notice(session: SessionState, binder: Binder) -> Notice:
	var updates := Updates.new()
	session.add_child(updates)
	updates.setup(session)
	var view := SubViewport.new()
	session.add_child(view)
	view.size = Vector2i(1536, 864)
	session.comfort.values.card_scale = 100
	var notice := Notice.new()
	view.add_child(notice)
	notice.setup(session, updates, binder)
	return notice


func _patch(peer: Peer, key: String, fields: Dictionary) -> void:
	var row: Dictionary = peer.mirror.agents[key]
	peer.deliver({"v":1, "type":"world.patch", "baseRev":peer.mirror.rev, "rev":peer.mirror.rev + 1,
		"ops":[{"op":"put", "collection":"agents", "key":key, "value":row.merged(fields, true)}]})


func test_alma_sleep_and_wake_update_the_same_desk_without_a_preview() -> void:
	var parts := _setup()
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var room: Node = parts[3]
	var lead := _lead(0).merged({"attention":"idle", "agentKind":"pi", "capabilities":{}, "plan":null}, true)
	lead.erase("previewStamp")
	var key: String = lead.key
	_snapshot(peer, {key:lead})
	var seat := binder.seating.location(key)
	var screen: Idle = binder.stations[seat.y - 1].screen
	check(screen.text.is_empty(), "awake idle desk has no fallback")
	_snapshot(peer, {key:lead.merged({"resting":true, "snippet":"Sleeping"})})
	check(binder.seating.location(key) == seat, "sleeping agent keeps its desk")
	check(screen.text == "Sleeping" and screen.lines == PackedStringArray(["Sleeping"]), "sleeping message is visible on the desk")
	_snapshot(peer, {key:lead})
	check(binder.seating.location(key) == seat and screen.text.is_empty(), "waking clears the message without moving the agent")
	binder._poll_previews(10000)
	check(_reads(peer).is_empty(), "sleeping message needs no preview read")
	room.free()


func test_delayed_off_floor_finish_dispatches_immediately_and_gets_a_full_hold() -> void:
	var parts := _setup()
	var session: SessionState = parts[0]
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var room: Node = parts[3]
	var notice := _notice(session, binder)
	var view := notice.get_viewport() as SubViewport
	var composer := LineEdit.new()
	view.add_child(composer)
	composer.grab_focus()
	var agents := {}
	for i in 6:
		var lead := _lead(i)
		agents[lead.key] = lead
	var key := "conv:west:7"
	agents[key] = _lead(7).merged({"key":key, "machineId":"west", "paneName":"Atlas"}, true)
	_snapshot(peer, agents, {"pc":MACHINE, "west":MACHINE.merged({"name":"Studio"})})
	check(binder.seating.location(key).x != binder.current_floor, "delayed answer is on another floor")
	binder._poll_previews(10000)
	var initial := _reads(peer)
	check(initial.size() == 4, "preload sends four reads per batch")
	for request in initial:
		_reply(peer, request, "Other desk")
	var card := notice.get_node("Card") as Control
	var badge := notice.get_node("Badge") as Control
	var flashes := []
	badge.visibility_changed.connect(func() -> void: flashes.append(badge.visible))
	_patch(peer, key, {"attention":"done", "finish":{"epoch":"first", "id":1}})
	notice.advance(0.25)
	check(not card.visible and flashes.is_empty() and notice.waiting_count() == 0, "no early toast, badge or jump target")
	# Urgent finish dispatches before the next regular batch window without sending preload reads early.
	binder._poll_previews(10250)
	var urgent := _reads(peer)
	check(urgent.size() == 1 and str(urgent[0].agent_key) == key, "active finish dispatches immediately without waiting for batch window")
	# Post-finish metadata changes must not cancel the in-flight finish read or wipe the visible reply.
	_patch(peer, key, {"contextPercent":47, "backgroundTasks":0, "plan":{"done":3, "total":3, "current":"Done"}})
	var answer := "The layout now fits on smaller screens. The tests cover the expanded card, the compact badge and the jump shortcut, including when a reply arrives late. ".repeat(3) + \
		"The desk glass wraps long replies nicely into nine lines now."
	check(answer.length() == 520, "exercise the full preview limit")
	_reply(peer, urgent[0], "\u001b[32m" + answer, "git diff", "a", true)
	var reply := card.get_node_or_null("Reply") as Label
	check(card.visible and reply and reply.visible and reply.text == answer, "first presentation includes the cleaned answer after metadata ticks")
	_patch(peer, key, {"contextPercent":48, "snippet":"updated"})
	check(card.visible and reply and reply.visible and reply.text == answer, "later metadata changes keep the visible toast reply intact")
	if reply:
		var hero := card.get_node("Conductor") as Label
		var context := card.get_node("Context") as Label
		check(hero.text == "Atlas" and context.text == "Garden  ·  Studio", "keep agent and location")
		for size: Vector2i in [Vector2i(1536, 864), Vector2i(280, 360), Vector2i(1280, 800)]:
			view.size = size
			session.comfort.values.card_scale = 100 if size.x == 1536 else 200
			session.comfort.changed.emit()
			check(reply.get_line_count() > 3 and reply.get_visible_line_count() == 3 and
				reply.text_overrun_behavior == TextServer.OVERRUN_TRIM_ELLIPSIS_FORCE, "three lines with ellipsis")
			check(reply.position.y >= hero.get_rect().end.y and reply.get_rect().end.y <= context.position.y and
				context.get_rect().end.y <= card.size.y and view.get_visible_rect().encloses(notice.occupied_rect()), "scaled card fits")
		var clicked := []
		notice.jump_requested.connect(func(target: String) -> void: clicked.append(target))
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = true
		click.position = card.position + context.get_rect().get_center()
		check(notice.handle(click) and clicked == [key] and view.gui_get_focus_owner() == composer, "expanded area jumps without focus theft")
	notice.advance(6.0)
	check(card.visible and card.modulate.a == 1 and reply and reply.visible and not badge.visible,
		"delayed reply is still fully visible six seconds after presentation")
	notice.advance(0.5)
	check(not card.visible and badge.visible and (badge.get_node("Summary") as Label).text == "F02 · Atlas" and
		badge.size.y == 64 and badge.get_child_count() == 2, "delayed reply hands off to the compact badge at 6.5 seconds from presentation")
	binder._poll_previews(11000)
	for request in _reads(peer):
		check(str(request.agent_key) != key, "the toast and metadata ticks did not queue another read for the finished lead")
		_reply(peer, request, "Late", "", "", true)
	check(not card.visible and badge.visible and peer.frames.is_empty(), "late previews never replay or mark seen")
	binder.travel(binder.seating.location(key).x)
	var screen := binder.stations[binder.seating.location(key).y - 1].screen
	check(screen.text == answer, "the three-line toast leaves the full reply on the desk")
	room.free()


func test_finish_cannot_reuse_monitor_history_or_a_replaced_occupant() -> void:
	var parts := _setup()
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var room: Node = parts[3]
	var session: SessionState = parts[0]
	var notice := _notice(session, binder)
	var a := "conv:pc:0"
	var b := "conv:pc:1"
	_snapshot(peer, {a:_lead(0), b:_lead(1)})
	binder._poll_previews(10000)
	for request in _reads(peer):
		_reply(peer, request, "Earlier reply", "", "a")
	_patch(peer, a, {"attention":"done"})
	var card := notice.get_node("Card") as Control
	var reply := card.get_node_or_null("Reply") as Label
	check(not card.visible and binder.stations[0].screen.text == "Earlier reply", "receiptless finish waits despite history")
	binder._poll_previews(13000)
	_reply(peer, _reads(peer)[0], "Earlier reply", "git diff", "a")
	check(card.visible and card.size.y == 102 and not reply.visible, "non-final delivery gives a normal notification")
	_activity(peer, a)
	binder._poll_previews(16000)
	_reply(peer, _reads(peer)[0], "Current reply", "", "a", true)
	check(not reply.visible and binder.stations[0].screen.text == "Current reply", "late answers only update the desk")
	_patch(peer, b, {"needsYou":true})
	check(card.size.y == 102 and not reply.visible, "urgent request never inherits an answer")
	_patch(peer, a, {"finish":{"epoch":"first", "id":1}})
	binder._poll_previews(19000)
	for request in _reads(peer):
		_reply(peer, request, "Queued answer", "", "a", true)
	check(card.size.y == 102 and not reply.visible, "delivery cannot preempt Needs you")
	notice.advance(Notice.HOLD)
	check(reply.visible and reply.text == "Queued answer", "matching result ready when queued finish opens")
	_patch(peer, a, {"finish":{"epoch":"first", "id":2}})
	check(not card.visible and not reply.visible, "same-key replacement waits for its own answer")
	binder._poll_previews(22000)
	var late := _reads(peer)[0]
	_patch(peer, a, {"previewStamp":"replacement"})
	_reply(peer, late, "Late", "", "a", true)
	binder._poll_previews(25000)
	_reply(peer, _reads(peer)[0], "Different session", "", "b", true)
	check(not card.visible, "neither the old ID nor the new occupant can present this toast")
	_patch(peer, a, {"finish":{"epoch":"first", "id":3}})
	binder._poll_previews(28000)
	_reply(peer, _reads(peer)[0], "Latest", "", "b", true)
	check(reply.visible, "a new finish can show a reply")
	_activity(peer, a)
	binder._poll_previews(31000)
	check(_reads(peer).is_empty() and binder.stations[0].screen.text == "Latest", "metadata preserves the final reply")
	_patch(peer, a, {"previewStamp":"new occupant"})
	check(not reply.visible and card.size.y == 102, "replacement withdraws the visible answer")
	room.free()


func test_unresolved_finish_refreshes_on_later_metadata_without_altering_toast() -> void:
	var parts := _setup()
	var session: SessionState = parts[0]
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var room: Node = parts[3]
	var notice := _notice(session, binder)
	var a := "conv:pc:0"
	_snapshot(peer, {a:_lead(0).merged({"contextPercent":1}, true)})
	binder._poll_previews(10000)
	_reply(peer, _reads(peer)[0], "Working...", "", "a")
	_patch(peer, a, {"attention":"done", "finish":{"epoch":"first", "id":1}, "contextPercent":2})
	binder._poll_previews(10250)
	var first := _reads(peer)
	check(first.size() == 1, "finish dispatches initial read")
	# A metadata bump while the initial finish read is still in flight does not cancel it and queues a follow-up if commentary returns.
	_patch(peer, a, {"contextPercent":3})
	_reply(peer, first[0], "Still running...", "git diff", "a")
	var card := notice.get_node("Card") as Control
	var reply := card.get_node_or_null("Reply") as Label
	check(binder.stations[0].screen.text == "Still running...", "initial non-final commentary lands on desk")
	binder._poll_previews(11250)
	var second := _reads(peer)
	check(second.size() == 1 and str(second[0].agent_key) == a, "in-flight metadata queues follow-up after non-final commentary")
	_reply(peer, second[0], "Still wrapping up...", "git diff", "a")
	check(card.visible and card.size.y == 102 and not reply.visible, "fallback toast presented without reply once queue drains")
	# Once the non-final toast is presented, a later metadata change queues a refresh without altering the toast.
	_patch(peer, a, {"contextPercent":4})
	binder._poll_previews(12250)
	var refresh := _reads(peer)
	check(refresh.size() == 1 and str(refresh[0].agent_key) == a, "metadata change on unresolved finish queues a refresh")
	_reply(peer, refresh[0], "Late final reply", "", "a", true)
	check(card.visible and card.size.y == 102 and not reply.visible and binder.stations[0].screen.text == "Late final reply",
		"late final reply updates the desk without altering the already-presented toast")
	_patch(peer, a, {"contextPercent":5})
	binder._poll_previews(13250)
	check(_reads(peer).is_empty(), "metadata changes stop re-queuing once the finish reply is final")
	room.free()


func test_metadata_during_in_flight_finish_read_preserves_final_reply() -> void:
	var parts := _setup()
	var session: SessionState = parts[0]
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var room: Node = parts[3]
	var notice := _notice(session, binder)
	var a := "conv:pc:0"
	_snapshot(peer, {a:_lead(0).merged({"contextPercent":1}, true)})
	binder._poll_previews(10000)
	_reply(peer, _reads(peer)[0], "Working...", "", "a")
	_patch(peer, a, {"attention":"done", "finish":{"epoch":"first", "id":1}, "contextPercent":2})
	binder._poll_previews(10250)
	var first := _reads(peer)
	check(first.size() == 1, "finish dispatches initial read")
	# Roster metadata can change while the finish read is still in flight.
	_patch(peer, a, {"contextPercent":3})
	_activity(peer, a)
	_patch(peer, a, {"contextPercent":4})
	_reply(peer, first[0], "Older final reply", "", "a", true)
	var card := notice.get_node("Card") as Control
	var reply := card.get_node_or_null("Reply") as Label
	check(card.visible and reply and reply.text == "Older final reply", "older final reply still presents on toast immediately")
	check(binder.stations[0].screen.text == "Older final reply", "older final reply paints immediately")
	binder._poll_previews(11250)
	check(_reads(peer).is_empty(), "a final reply needs no metadata refresh")
	room.free()


func test_timeout_keeps_other_unread_items_and_late_results_cannot_fill_or_restart() -> void:
	var parts := _setup()
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var session: SessionState = parts[0]
	var room: Node = parts[3]
	var notice := _notice(session, binder)
	var a := "conv:pc:0"
	var b := "conv:pc:1"
	_snapshot(peer, {a:_lead(0), b:_lead(1).merged({"attention":"done", "paneName":"Beryl"}, true)})
	_patch(peer, a, {"attention":"done"})
	binder._poll_previews(10000)
	var late := _reads(peer)[0]
	var card := notice.get_node("Card") as Control
	var badge := notice.get_node("Badge") as Control
	notice.advance(1.0)
	check(not card.visible and badge.visible and notice.next_target() == b and notice.waiting_count() == 1,
		"waiting for a finish does not hide another unread badge")
	notice.advance(1.7)
	check(not card.visible, "remote finish still waits past 2.7 seconds before falling back")
	notice.advance(2.8)
	check(card.visible and card.size.y == 102 and not badge.visible, "silent read falls back before desk retry")
	notice.advance(6.0)
	_reply(peer, late, "Too late", "", "a", true)
	check(card.visible and card.size.y == 102, "late delivery cannot resize the fallback")
	notice.advance(0.5)
	check(not card.visible and badge.visible and notice.waiting_count() == 2, "fallback gets one full hold")
	room.free()


func test_pending_finish_is_cancelled_by_seen_focus_or_disconnect() -> void:
	var parts := _setup()
	var session: SessionState = parts[0]
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var room: Node = parts[3]
	var notice := _notice(session, binder)
	var key := "conv:pc:0"
	_snapshot(peer, {key:_lead(0)})
	var tick := 10000
	for reason: String in ["seen", "focus", "disconnect"]:
		_patch(peer, key, {"attention":"done", "finishSeen":false, "finish":{"id":tick}})
		binder._poll_previews(tick)
		var late := _reads(peer)[0]
		check(not notice.visible, "no early presentation before " + reason)
		match reason:
			"seen": _patch(peer, key, {"finishSeen":true})
			"focus":
				session.focused_agent_key = key
				session.focus_changed.emit(key)
			"disconnect": peer.deliver({"v":1, "type":"link.state", "state":"reconnecting"})
		_reply(peer, late, "Discarded", "", "a", true)
		notice.advance(5.5)
		check(not notice.visible, "no stale presentation after " + reason)
		session.focused_agent_key = ""
		tick += 3000
	room.free()


func test_preload_every_floor_once_without_camera_or_movement_requests() -> void:
	var parts := _setup()
	var session: SessionState = parts[0]
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var room: Node = parts[3]
	var agents := {}
	for n in 4:
		var lead := _lead(n)
		agents[lead.key] = lead
	var west := _lead(9).merged({"key":"conv:west:9", "machineId":"west"}, true)
	agents[west.key] = west
	var expected := agents.keys()
	agents.helper = _lead(5).merged({"key":"helper", "parentKey":"conv:pc:0", "helper":true}, true)
	agents.resting = _lead(6).merged({"key":"resting", "capabilities":{}}, true)
	agents.unsupported = _lead(7).merged({"key":"unsupported", "capabilities":{}}, true)
	var machines := {"pc":MACHINE, "west":MACHINE}
	_snapshot(peer, agents, machines)
	var camera := Camera3D.new()
	room.add_child(camera)
	camera.global_position = Vector3(0, 60, 0)
	camera.make_current()
	binder.range_eye = camera
	var seen := []
	for tick: int in [10000, 11000]:
		binder._poll_previews(tick)
		var reads := _reads(peer)
		check(reads.size() == (4 if tick == 10000 else 2), "at most four passive requests per batch")
		for request in reads:
			check(request.keys().size() == 4 and not str(request.id).is_empty(), "only ID and key accompany the request")
			seen.append(request.agent_key)
			_reply(peer, request, "Reply \u001b[31m" + str(request.agent_key), "git diff")
		_activity(peer, "conv:pc:0")
		binder._poll_previews(tick + 999)
		check(peer.frames.is_empty(), "no bursts during preload")
	check(seen.slice(0, 5) == expected, "a busy lead waits behind all five first loads, including another floor")
	check(session.focused_agent_key == "", "no focus, attachment or receipt")
	binder.range_eye = null
	var first := binder.stations[binder.seating.location("conv:pc:0").y - 1].screen
	check(first.text == "Reply conv:pc:0" and first.command == "git diff", "show only the desk's own safe text and action")
	# Drain the final activity, then move the camera, switch floors and replay the roster.
	binder._poll_previews(12000)
	for request in _reads(peer):
		_reply(peer, request, "")
	binder._poll_previews(3_600_000)
	binder.travel(2)
	var west_screen := binder.stations[binder.seating.location(str(west.key)).y - 1].screen
	check(west_screen.text == "Reply conv:west:9" and west_screen.command == "", "an unseen floor already has the reply but no expired command")
	_snapshot(peer, peer.mirror.agents.duplicate(true), machines)
	binder._poll_previews(3_610_000)
	binder.travel(1)
	var glass := binder.desk_for_agent("conv:pc:0").get_node("monitor_surface") as Node3D
	camera.global_position = glass.to_global(Vector3(0, 0, 2))
	camera.look_at(glass.global_position)
	binder._poll_previews(3_620_000)
	check(first.text == "Reply conv:pc:0" and first.command == "", "returning immediately restores the right reply")
	check(peer.frames.is_empty(), "time, walking, travel and equivalent rosters trigger zero requests")
	room.free()


func test_work_refreshes_on_the_current_floor_without_roster_activity() -> void:
	var parts := _setup()
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var room: Node = parts[3]
	var a := "conv:pc:0"
	var b := "conv:west:0"
	_snapshot(peer, {a:_lead(0), b:_lead(1).merged({"key":b, "machineId":"west"}, true)}, {"pc":MACHINE, "west":MACHINE})
	check(binder.seating.location(a).x == 1 and binder.seating.location(b).x == 2, "one active desk on each floor")
	binder._poll_previews(10_000)
	for request in _reads(peer):
		_reply(peer, request, "Checking the dial.", "", "a", false, "Fix the dial", {"steps":["Reading src/dial.ts"]})
	var screen := binder.stations[binder.seating.location(a).y - 1].screen
	check(screen.text == "Checking the dial.", "show initial commentary")
	binder._poll_previews(13_499)
	check(_reads(peer).is_empty(), "wait for the refresh interval")
	binder._poll_previews(13_500)
	var refreshed := _reads(peer)
	check(refreshed.size() == 1 and str(refreshed[0].agent_key) == a, "only the current floor refreshes")
	if refreshed.is_empty():
		room.free()
		return
	binder._poll_previews(17_000)
	check(_reads(peer).is_empty(), "do not overlap a pending refresh")
	_reply(peer, refreshed[0], "The dial is moving now.", "", "a", false, "Fix the dial", {"steps":["Running tests"]})
	check(screen.text == "The dial is moving now." and binder._previews[a].work == {"steps":["Running tests"]}, "paint new commentary and tool steps")
	binder.travel(2)
	binder._poll_previews(20_500)
	var west := _reads(peer)
	check(west.size() == 1 and str(west[0].agent_key) == b, "refresh follows the current floor")
	_patch(peer, b, {"attention":"done", "finish":{"id":1}})
	binder._poll_previews(21_500)
	for request in _reads(peer):
		_reply(peer, request, "Fixed.", "", "a", true)
	binder._poll_previews(26_000)
	check(_reads(peer).is_empty(), "a finished desk no longer refreshes")
	room.free()


func test_activity_during_read_coalesces_and_missed_reads_retry_only_once() -> void:
	var parts := _setup()
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var room: Node = parts[3]
	var lead := _lead(0)
	_snapshot(peer, {lead.key:lead})
	var screen: Idle = binder.stations[0].screen
	check(screen.text == "Plan step 0", "plan fallback before the first update")
	binder._poll_previews(10000)
	var reads := _reads(peer)
	check(reads.size() == 1, "preload without any camera")
	if reads.is_empty():
		room.free()
		return
	for n in 30:
		_activity(peer, str(lead.key))
		_activity(peer, "stranger")
	_reply(peer, reads[0], "First", "git diff", "a")
	binder._poll_previews(10999)
	check(peer.frames.is_empty(), "activity cannot bypass the shared budget")
	binder._poll_previews(11000)
	var pending := _reads(peer)
	check(pending.size() == 1, "a burst during the read queues one follow-up")
	binder._poll_previews(20000)
	check(peer.frames.is_empty(), "no overlap with a slow read")
	binder._poll_previews(26000)
	var retry := _reads(peer)
	check(retry.size() == 1 and str(retry[0].id) != str(pending[0].id), "a missed read retries with a fresh ID")
	_reply(peer, pending[0], "Late", "git status", "a")
	check(screen.text == "First" and screen.command == "", "only the action and pending ID expire")
	binder._poll_previews(39000)
	binder._poll_previews(3_600_000)
	check(peer.frames.is_empty(), "stop after one retry, even while working")
	_reply(peer, retry[0], "Too late", "git log", "a")
	check(screen.text == "First", "an expired retry cannot paint")
	lead.plan.current = "Another step"
	_snapshot(peer, {lead.key:lead})
	binder._poll_previews(3_603_000)
	_reply(peer, _reads(peer)[0], "New", "Read file", "a")
	check(screen.text == "New" and screen.command == "Read file", "same-status plan activity restarts a stalled desk")
	room.free()


func test_watch_only_reply_survives_turns_but_not_identity_or_availability_changes() -> void:
	var parts := _setup()
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var room: Node = parts[3]
	var key := "conv:pc:0"
	var lead := _lead(0).merged({"target":null, "attention":"done",
		"finish":{"epoch":"one", "id":1}}, true)
	var machines := {"pc":MACHINE.merged({"drive":false}, true)}
	_snapshot(peer, {key:lead}, machines)
	var screen := binder.stations[0].screen
	var tick := 10000
	for field: String in ["attention", "finish", "pendingPrompt", "changedAt", "previewStamp", "terminal", "offline", "away", "reconnect", "removed"]:
		binder._poll_previews(tick)
		var reads := _reads(peer)
		check(reads.size() == 1 and str(reads[0].agent_key) == key, field + ": the unbound lead is readable without drive")
		if reads.is_empty():
			break
		_reply(peer, reads[0], "The fix is ready.", "3 tool calls")
		check(screen.text == "The fix is ready." and screen.command == "3 tool calls", "show answer and tool count")
		_activity(peer, key)
		binder._poll_previews(tick + 3000)
		var pending := _reads(peer)[0]
		match field:
			"attention": lead.attention = "idle"
			"finish": lead.finish.id += 1
			"pendingPrompt": lead.pendingPrompt = true
			"changedAt": lead.changedAt += 1
			"previewStamp": lead.previewStamp = "replacement"
			"terminal": lead.terminalId = "reused"
			"offline": machines.pc = MACHINE.merged({"state":"disconnected"}, true)
			"away": lead.freshness = "away"
			"reconnect": peer.deliver({"v":1, "type":"link.state", "state":"reconnecting"})
		_snapshot(peer, {} if field == "removed" else {key:lead}, machines)
		_reply(peer, pending, "Late reply", "git diff")
		var keep := field in ["attention", "finish", "pendingPrompt", "changedAt"]
		check((screen.text == "The fix is ready.") == keep and screen.text != "Late reply" and screen.command == "", field + ": discard pending reads and stale actions")
		if field in ["offline", "away", "reconnect", "removed"]:
			_activity(peer, key)
			binder._poll_previews(tick + 6000)
			check(peer.frames.is_empty(), field + ": an invalid lead cannot be queued")
			lead.freshness = "live"
			machines.pc = MACHINE
			peer.deliver({"v":1, "type":"link.state", "state":"connected"})
			_snapshot(peer, {key:lead}, machines)
			check(screen.text != "The fix is ready.", "never resurrect an evicted reply")
		tick += 10000
	room.free()


func test_native_history_and_empty_updates_on_a_reused_monitor() -> void:
	var parts := _setup()
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var room: Node = parts[3]
	var lead := _lead(0)
	var west := _lead(9).merged({"key":"conv:west:9", "machineId":"west"}, true)
	_snapshot(peer, {lead.key:lead, west.key:west}, {"pc":MACHINE, "west":MACHINE})
	var screen := binder.stations[0].screen
	var tick := 10000
	for step: Array in [
		["a", "First answer", "git status", "First answer"],
		["a", "", "Read file", "First answer"],
		["a", "", "", "First answer"],
		["a", "New answer", "", "New answer"],
		["b", "", "Edit file", "Plan step 0"],
		["b", "Other answer", "Read file", "Other answer"],
		["", "", "", "Plan step 0"],
	]:
		_activity(peer, str(lead.key))
		binder._poll_previews(tick)
		for request in _reads(peer):
			if request.agent_key == west.key:
				_reply(peer, request, "West")
				continue
			binder.travel(2)
			_reply(peer, request, str(step[1]), str(step[2]), str(step[0]))
			check(screen.text != str(step[1]) or str(step[1]).is_empty(), "an off-floor read cannot paint the current occupant")
			binder.travel(1)
		check(screen.text == str(step[3]) and screen.command == str(step[2]), "reply and action after %s" % [step])
		tick += 3000
	room.free()


func test_seated_desk_is_not_previewed() -> void:
	var parts := _setup()
	var session: SessionState = parts[0]
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var room: Node = parts[3]
	var lead := _lead(0)
	_snapshot(peer, {lead.key:lead})
	# Sitting down still needs a camera in reach; preload does not.
	var camera := Camera3D.new()
	room.add_child(camera)
	camera.make_current()
	var glass := binder.desk_for_agent(str(lead.key)).get_node("monitor_surface") as Node3D
	camera.global_position = glass.to_global(Vector3(0, 0.15, 2.0))
	session.focus(str(lead.key))
	check(session.focused_agent_key == str(lead.key), "seated at the desk")
	peer.frames.clear()
	binder._poll_previews(10_000)
	check(peer.frames.is_empty(), "the live terminal needs no preview, attachment or seen receipt")
	room.free()


func test_other_desks_can_change_during_a_lamp_fade_and_preview_updates() -> void:
	var parts := _setup()
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var room: Node = parts[3]
	var lead := _lead(0)
	var other := _lead(1)
	lead.needsYou = true
	other.capabilities = {}
	_snapshot(peer, {lead.key:lead, other.key:other})
	var desk := binder.stations[0]
	var row: Dictionary = peer.mirror.agents[lead.key]
	row.needsYou = false
	peer.mirror.changed.emit()
	var fade := desk.cues._pulse
	check(not desk.cues.raised and fade.is_running(), "an in-place edit starts the fade back to warm")
	_patch(peer, str(other.key), {"attention":"idle"})
	check(fade.is_running(), "a neighbour changing status leaves the fade running")
	binder._poll_previews(10_000)
	_reply(peer, _reads(peer)[0], "Reviewing", "git diff")
	var changes := []
	binder.changed.connect(func() -> void: changes.append(desk.screen.command))
	peer.mirror.changed.emit()
	check(changes == ["git diff"] and fade.is_running(), "an unchanged refresh still signals without repainting")
	binder._poll_previews(25_000)
	peer.mirror.changed.emit()
	check(changes == ["git diff", ""] and fade.is_running(), "the action expires without restarting the lamp")
	_activity(peer, str(lead.key))
	binder._poll_previews(26_000)
	_reply(peer, _reads(peer)[0], "Reviewing", "git diff")
	check(desk.screen.command == "git diff", "the same action can return after expiry")
	room.free()


func test_prompt_and_age_lifecycle_across_refreshes_and_floors() -> void:
	var parts := _setup()
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var room: Node = parts[3]
	var base := 1_700_000_000_000
	var lead := _lead(0).merged({"changedAt":base}, true)
	var west := _lead(9).merged({"key":"conv:west:9", "machineId":"west", "changedAt":base}, true)
	_snapshot(peer, {lead.key:lead, west.key:west}, {"pc":MACHINE, "west":MACHINE})
	var screen := binder.stations[0].screen
	binder._poll_previews(10_000)
	for request in _reads(peer):
		if request.agent_key == lead.key:
			_reply(peer, request, "Auth redirects pass now.", "git diff", "a", false, "Fix auth redirects")
		else:
			_reply(peer, request, "West reply", "", "w", false, "West prompt")
	check(screen.prompt == "Fix auth redirects" and screen.text == "Auth redirects pass now." and screen.command == "git diff",
		"initial preview paints prompt, reply and command")
	# Action expiry keeps both reply and prompt.
	binder._poll_previews(25_000)
	check(screen.prompt == "Fix auth redirects" and screen.text == "Auth redirects pass now." and screen.command == "",
		"action expiry retains prompt and reply")
	# Empty refresh in the same conversation retains prompt and reply.
	_activity(peer, str(lead.key))
	binder._poll_previews(26_000)
	_reply(peer, _reads(peer)[0], "", "", "a", false, "")
	check(screen.prompt == "Fix auth redirects" and screen.text == "Auth redirects pass now.",
		"empty refresh keeps prompt and reply")
	# A later frame with a new prompt but no replacement reply keeps the retained reply's prompt.
	_activity(peer, str(lead.key))
	binder._poll_previews(27_000)
	_reply(peer, _reads(peer)[0], "", "3 tool calls", "a", false, "Now inspect CSS")
	check(screen.prompt == "Fix auth redirects" and screen.text == "Auth redirects pass now." and screen.command == "3 tool calls",
		"retained reply never takes on a newer turn's prompt")
	# Traveling away and back restores prompt from memory without re-reading.
	binder.travel(2)
	check(screen.prompt == "West prompt", "floor two shows its own prompt")
	binder.travel(1)
	check(screen.prompt == "Fix auth redirects", "returning restores cached prompt")
	# A new reply without a prompt (e.g. filtered secret prompt) clears the old prompt.
	_activity(peer, str(lead.key))
	binder._poll_previews(28_000)
	_reply(peer, _reads(peer)[0], "Rotated.", "", "a", false, "")
	check(screen.prompt == "" and screen.text == "Rotated.", "new reply with empty prompt clears stale prompt")
	# A new conversation with a prompt before any reply shows the prompt above the plan step,
	# and can update its prompt while still without a reply.
	_activity(peer, str(lead.key))
	binder._poll_previews(30_000)
	_reply(peer, _reads(peer)[0], "", "Read file", "b", false, "Start build")
	check(screen.prompt == "Start build" and screen.text == "Plan step 0" and screen.command == "Read file",
		"new conversation shows prompt above fallback plan")
	_activity(peer, str(lead.key))
	binder._poll_previews(31_000)
	_reply(peer, _reads(peer)[0], "", "Edit file", "b", false, "Refine build")
	check(screen.prompt == "Refine build" and screen.text == "Plan step 0" and screen.command == "Edit file",
		"prompt updates when no reply is retained yet")
	_activity(peer, str(lead.key))
	binder._poll_previews(32_000)
	_reply(peer, _reads(peer)[0], "", "Read file", "b", false, "")
	check(screen.prompt == "" and screen.text == "Plan step 0" and screen.command == "Read file",
		"filtered or empty prompt clears previous prompt when no reply is retained")
	# Periodic age refresh updates live station ages deterministically.
	binder._update_screen_ages(base + 180_000)
	check(screen.age == "3m ago", "age refresh updates station screen")
	binder._next_screen_age = 0 # Due on the next frame, even with traffic in between.
	for i in 3:
		peer.mirror.changed.emit()
	check(binder._next_screen_age == 0, "frequent refreshes do not postpone the age tick")
	binder._update_screen_ages(base + 7_200_000)
	check(screen.age == "2h ago", "age refresh advances across hours")
	room.free()


func test_working_turn_replaces_the_last_exchange_and_rests_on_the_reply() -> void:
	var parts := _setup()
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var room: Node = parts[3]
	var key := "conv:pc:0"
	_snapshot(peer, {key:_lead(0).merged({"attention":"idle", "plan":null}, true)})
	var screen := binder.stations[0].screen
	var tick: Array[int] = [10_000]
	var read := func(text: String, prompt: String, work: Variant, conversation := "a") -> void:
		_activity(peer, key)
		binder._poll_previews(tick[0])
		tick[0] += 1000
		var frame := {"v":1, "type":"desk.preview", "id":_reads(peer)[0].id, "agent_key":key, "text":text, "command":"git diff",
			"prompt":prompt, "conversation":conversation.repeat(64)}
		if work != null:
			frame.work = work
		peer.deliver(frame)
	read.call("Auth is fixed.", "Fix auth", null)
	_patch(peer, key, {"attention":"working", "changedAt":1_700_000_100_000})
	check(screen.working and screen.prompt == "" and screen.text == "" and screen.steps.is_empty(), "a new turn clears the last exchange before its first read")
	read.call("", "Now the menu", {"steps":["Reading ui/menu.gd"]})
	check(screen.working and screen.prompt == "Now the menu" and screen.text == "", "the new request replaces the old exchange at once")
	read.call("Found it.", "Now the menu", {"steps":["Reading ui/menu.gd", "Running tests"]})
	check(screen.text == "Found it." and Array(screen.steps) == ["Reading ui/menu.gd", "Running tests"], "note and steps advance")
	binder._poll_previews(tick[0] + 20_000)
	tick[0] += 40_000
	check(screen.working and screen.steps.size() == 2, "a long quiet step stays on the glass")
	_reads(peer)
	binder.travel(1)
	check(screen.working and screen.prompt == "Now the menu", "a repaint keeps the turn")
	read.call("", "", null)
	check(screen.working and screen.text == "Found it.", "an unreadable refresh keeps the turn")
	_patch(peer, key, {"pendingPrompt":true})
	check(screen.working and screen.alert == "Approval pending" and screen.steps.size() == 2, "an approval keeps the step it asks about")
	_patch(peer, key, {"pendingPrompt":false, "attention":"done", "finish":{"epoch":"first", "id":1}})
	check(not screen.working and screen.steps.is_empty() and screen.text == "Found it.", "a finish leaves the working layout")
	_patch(peer, key, {"attention":"working", "changedAt":1_700_000_200_000})
	check(screen.working and screen.steps.is_empty() and screen.text == "", "a new turn never revives the previous steps")
	read.call("", "Third", {"steps":["Building"]})
	read.call("", "", null, "b")
	check(not screen.working and screen.prompt == "", "another conversation clears the turn")
	room.free()
