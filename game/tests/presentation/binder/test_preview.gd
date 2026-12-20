extends "res://tests/case.gd"

const Binder = preload("res://core/presentation/desk_binder.gd")
const SessionState = preload("res://core/session.gd")
const Meridian = preload("res://worlds/meridian/meridian.tscn")
const Idle = preload("res://worlds/meridian/desk/idle_screen.gd")
const MACHINE := {"state":"connected", "freshness":"live", "drive":true}


class Peer extends "res://core/link/link.gd":
	var frames: Array[Dictionary] = []
	func send(frame: Dictionary) -> void:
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


func _reply(peer: Peer, request: Dictionary, text: String, command := "", conversation := "") -> void:
	var frame := {"v":1, "type":"desk.preview", "id":request.id, "agent_key":request.agent_key,
		"text":text, "command":command}
	if conversation:
		frame.conversation = conversation.repeat(64)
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
	peer.deliver({"v":1, "type":"desk.preview.changed", "agent_key":key})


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
	agents.refused = _lead(6).merged({"key":"refused", "refusal":{"code":"unconfirmed"}}, true)
	agents.unsupported = _lead(7).merged({"key":"unsupported", "capabilities":{}}, true)
	var machines := {"pc":MACHINE, "west":MACHINE}
	_snapshot(peer, agents, machines)
	var camera := Camera3D.new()
	room.add_child(camera)
	camera.global_position = Vector3(0, 60, 0)
	camera.make_current()
	binder.range_eye = camera
	var seen := []
	for tick: int in [10000, 13000, 16000]:
		binder._poll_previews(tick)
		check(peer.frames.size() == 2, "only two passive requests per batch")
		for request in _reads(peer):
			check(request.keys().size() == 4 and not str(request.id).is_empty(), "only ID and key accompany the request")
			seen.append(request.agent_key)
			_reply(peer, request, "Reply \u001b[31m" + str(request.agent_key), "git diff")
		_activity(peer, "conv:pc:0")
		binder._poll_previews(tick + 2999)
		check(peer.frames.is_empty(), "no bursts during preload")
	check(seen.slice(0, 5) == expected, "a busy lead waits behind all five first loads, including another floor")
	check(session.focused_agent_key == "", "no focus, attachment or receipt")
	binder.range_eye = null
	var first := binder.stations[binder.seating.location("conv:pc:0").y - 1].screen
	check(first.text == "Reply conv:pc:0" and first.command == "git diff", "show only the desk's own safe text and action")
	# Drain the final activity, then move the camera, switch floors and replay the roster.
	binder._poll_previews(19000)
	for request in _reads(peer):
		_reply(peer, request, "")
	binder._poll_previews(3_600_000)
	binder.travel(2)
	var west_screen := binder.stations[binder.seating.location(str(west.key)).y - 1].screen
	check(west_screen.text == "Reply conv:west:9" and west_screen.command == "", "an unseen floor already has the reply but no expired command")
	_snapshot(peer, agents, machines)
	binder._poll_previews(3_610_000)
	binder.travel(1)
	var glass := binder.desk_for_agent("conv:pc:0").get_node("monitor_surface") as Node3D
	camera.global_position = glass.to_global(Vector3(0, 0, 2))
	camera.look_at(glass.global_position)
	binder._poll_previews(3_620_000)
	check(first.text == "Reply conv:pc:0" and first.command == "", "returning immediately restores the right reply")
	check(peer.frames.is_empty(), "time, walking, travel and equivalent rosters trigger zero requests")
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
	binder._poll_previews(12999)
	check(peer.frames.is_empty(), "activity cannot bypass the shared budget")
	binder._poll_previews(13000)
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
	var key := "term:pc:pane0"
	var lead := _lead(0).merged({"key":key, "keyKind":"term", "target":null, "attention":"done",
		"previewRevision":7, "finish":{"epoch":"one", "id":1}}, true)
	var machines := {"pc":MACHINE.merged({"drive":false}, true)}
	_snapshot(peer, {key:lead}, machines)
	var screen := binder.stations[0].screen
	var tick := 10000
	for field: String in ["previewRevision", "attention", "finish", "pendingPrompt", "changedAt", "previewStamp", "terminal", "refusal", "offline", "away", "reconnect", "removed"]:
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
			"previewRevision": lead.previewRevision += 1
			"attention": lead.attention = "idle"
			"finish": lead.finish.id += 1
			"pendingPrompt": lead.pendingPrompt = true
			"changedAt": lead.changedAt += 1
			"previewStamp": lead.previewStamp = "replacement"
			"terminal": lead.terminalId = "reused"
			"refusal": lead.refusal = {"code":"unconfirmed"}
			"offline": machines.pc = MACHINE.merged({"state":"disconnected"}, true)
			"away": lead.freshness = "away"
			"reconnect": peer.deliver({"v":1, "type":"link.state", "state":"reconnecting"})
		_snapshot(peer, {} if field == "removed" else {key:lead}, machines)
		_reply(peer, pending, "Late reply", "git diff")
		var keep := field in ["previewRevision", "attention", "finish", "pendingPrompt", "changedAt"]
		check((screen.text == "The fix is ready.") == keep and screen.text != "Late reply" and screen.command == "", field + ": discard pending reads and stale actions")
		if field in ["refusal", "offline", "away", "reconnect", "removed"]:
			_activity(peer, key)
			binder._poll_previews(tick + 6000)
			check(peer.frames.is_empty(), field + ": an invalid lead cannot be queued")
			lead.erase("refusal")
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
