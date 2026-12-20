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
		var parsed: Variant = JSON.parse_string(JSON.stringify(frame))
		if parsed is Dictionary:
			var message: Dictionary = parsed
			receive(message)


func _lead(n: int) -> Dictionary:
	return {"key":"conv:pc:%d" % n, "machineId":"pc", "workspaceId":"garden", "workspaceLabel":"Garden",
		"paneId":"pane%d" % n, "terminalId":"terminal%d" % n, "agentKind":"codex", "freshness":"live", "previewStamp":"stamp%d" % n,
		"attention":"working", "changedAt":1_700_000_000_000 + n, "target":{"binding":"b%d" % n},
		"plan":{"done":1, "total":3, "current":"Plan step %d" % n}, "capabilities":{"reply_final":true}}


func _reads(peer: Peer) -> Array[Dictionary]:
	return peer.frames.filter(func(f: Dictionary) -> bool: return f.get("type") == "desk.preview.read")


func _reply(session: SessionState, request: Dictionary, text: String, command := "") -> void:
	session.link.receive({"v":1, "type":"desk.preview", "id":request.id, "agent_key":request.agent_key,
		"text":text, "command":command})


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
	var agents := {}
	for n in 4:
		var lead := _lead(n)
		agents[lead.key] = lead
	agents.helper = {"key":"helper", "machineId":"pc", "parentKey":"conv:pc:0", "helper":true,
		"attention":"working", "freshness":"live"}
	session.mirror.apply({"type":"world.snapshot", "rev":1, "agents":agents, "machines":{"pc":MACHINE}})
	var camera := Camera3D.new()
	camera.fov = 80
	room.add_child(camera)
	camera.make_current()
	return [session, peer, binder, room, camera, agents]


# Stand 2 m in front of a monitor, as when walking past a desk.
func _stand_at(camera: Camera3D, desk: Node3D) -> void:
	var glass := desk.get_node("monitor_surface") as Node3D
	camera.global_position = glass.to_global(Vector3(0, 0.15, 2.0))
	camera.look_at(glass.global_position)


func test_nearby_visible_leads_show_their_own_update_and_command() -> void:
	var parts := _setup()
	var session: SessionState = parts[0]
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var camera: Camera3D = parts[4]
	var first := binder.desk_for_agent("conv:pc:0")
	_stand_at(camera, first)
	binder._poll_previews(10_000)
	var reads := _reads(peer)
	check(reads.size() >= 1 and reads.size() <= 2, "only the nearest visible leads, two at most")
	check(reads.any(func(f: Dictionary) -> bool: return f.agent_key == "conv:pc:0"), "the desk in front is read")
	check(not reads.any(func(f: Dictionary) -> bool: return f.agent_key == "helper"), "helpers are never read")
	for f: Dictionary in reads:
		check(f.keys().size() == 4 and str(f.get("v")) == "1" and not str(f.get("id", "")).is_empty(), "read carries only a request ID and the lead key")
	var screen: Idle = binder.stations[binder.seating.location("conv:pc:0").y - 1].screen
	check(screen.text == "Plan step 0" and screen.command == "", "plan fallback before the first update")
	var request: Dictionary = reads.filter(func(f: Dictionary) -> bool: return f.agent_key == "conv:pc:0")[0]
	_reply(session, request, "Wiring the desk preview\u001b[31m into the binder", "git diff")
	check(screen.text == "Wiring the desk preview into the binder" and screen.command == "git diff", "show the agent's own update")
	for other: Dictionary in reads:
		if other != request:
			_reply(session, other, "Other desk update")
			var place := binder.seating.location(str(other.agent_key))
			check(binder.stations[place.y - 1].screen.text == "Other desk update", "a second nearby desk gets its own update")
	check(screen.text == "Wiring the desk preview into the binder", "one desk's reply never paints another")

	peer.frames.clear()
	binder._poll_previews(10_500)
	check(_reads(peer).is_empty(), "no request storm between refreshes")
	binder._poll_previews(13_500)
	check(_reads(peer).size() >= 1, "nearby desks refresh on a slow cadence")

	# Overview flies above the floor and must not trigger reads.
	peer.frames.clear()
	camera.global_position = Vector3(0, 60, 0)
	camera.look_at(Vector3.ZERO, Vector3.FORWARD)
	binder._poll_previews(20_000)
	check(_reads(peer).is_empty(), "distant overview camera reads nothing")
	var room: Node = parts[3]
	room.free() # Also frees the session added to it.


func test_walking_preview_starts_at_ten_metres() -> void:
	var parts := _setup()
	var session: SessionState = parts[0]
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var camera: Camera3D = parts[4]
	var key := "conv:pc:0"
	peer.deliver({"v":1, "type":"world.snapshot", "rev":2, "agents":{key:_lead(0)}, "machines":{"pc":MACHINE}})
	var glass := binder.desk_for_agent(key).get_node("monitor_surface") as Node3D
	camera.global_position = glass.to_global(Vector3(0, 0, 10.1))
	camera.look_at(glass.global_position)
	binder._poll_previews(10_000)
	check(_reads(peer).is_empty(), "no reads beyond 10 m")
	camera.global_position = glass.to_global(Vector3(0, 0, 10))
	binder.range_eye = camera
	binder._poll_previews(13_000)
	check(_reads(peer).is_empty(), "overview never reads even with a desk in range")
	binder.range_eye = null
	binder._poll_previews(16_000)
	var reads := _reads(peer)
	check(reads.size() == 1, "start reading at 10 m, before reaching the old 5 m limit")
	for request in reads:
		_reply(session, request, "Already here")
	var screen := binder.stations[binder.seating.location(key).y - 1].screen
	check(screen.text == "Already here", "show the preview on approach")
	var room: Node = parts[3]
	room.free()


func test_four_visible_desks_share_two_reads_every_three_seconds() -> void:
	var parts := _setup()
	var session: SessionState = parts[0]
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var camera: Camera3D = parts[4]
	var agents: Dictionary = parts[5]
	# Keep all four screens in view, with the farthest first in the roster.
	camera.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.15, 0))
	for n in 4:
		var desk := binder.desk_for_agent("conv:pc:%d" % n)
		desk.global_transform = Transform3D(Basis.IDENTITY, Vector3(n - 1.5, 0, -9 + n * 2))
	var far := binder.stations[binder.seating.location("conv:pc:0").y - 1].screen
	for batch in 6:
		var tick := 10_000 + batch * 3000
		peer.frames.clear()
		binder._poll_previews(tick)
		var keys := []
		for request in _reads(peer):
			keys.append(request.agent_key)
			if request.agent_key != "conv:pc:0":
				_reply(session, request, "")
			elif batch == 3: # The first attempt went unanswered.
				peer.deliver({"v":1, "type":"desk.preview", "id":request.id, "agent_key":request.agent_key,
					"conversation":"a".repeat(64), "text":"Recovered", "command":""})
			elif batch == 5:
				peer.deliver({"v":1, "type":"desk.preview", "id":request.id, "agent_key":request.agent_key,
					"conversation":"b".repeat(64), "text":"", "command":""})
		var expected := ["conv:pc:3", "conv:pc:2"] if batch % 2 == 0 else ["conv:pc:1", "conv:pc:0"]
		check(keys == expected, "batch %d: nearest first, then rotate even after empty reads" % batch)
		if batch == 3:
			check(far.text == "Recovered", "a distant desk retries after a missed response")
		if batch == 5:
			check(far.text == "Plan step 0", "a later native history change clears the distant reply")
		# Prompt changes must not buy extra reads or restart first-load priority.
		agents["conv:pc:3"].changedAt += 1
		session.mirror.apply({"type":"world.snapshot", "rev":batch + 2, "agents":agents, "machines":{"pc":MACHINE}})
		peer.frames.clear()
		binder._poll_previews(tick + 250)
		binder._poll_previews(tick + 2999)
		check(_reads(peer).is_empty(), "no bursts between batches")
	var room: Node = parts[3]
	room.free()


func test_late_or_stale_updates_are_discarded_on_identity_and_turn_changes() -> void:
	var parts := _setup()
	var session: SessionState = parts[0]
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var camera: Camera3D = parts[4]
	var agents: Dictionary = parts[5]
	var key := "conv:pc:0"
	_stand_at(camera, binder.desk_for_agent(key))
	var screen: Idle = binder.stations[binder.seating.location(key).y - 1].screen
	var snapshot := {"type":"world.snapshot", "rev":2, "agents":agents, "machines":{"pc":MACHINE}}
	for change: String in ["turn", "terminal", "away", "reconnect", "late"]:
		peer.frames.clear()
		binder._poll_previews(100_000 * (["turn", "terminal", "away", "reconnect", "late"].find(change) + 1))
		var request: Dictionary = _reads(peer).filter(func(f: Dictionary) -> bool: return f.agent_key == key)[0]
		_reply(session, request, "Old update", "bun test")
		check(screen.text == "Old update", "%s: shown while current" % change)
		peer.frames.clear()
		binder._poll_previews(100_000 * (["turn", "terminal", "away", "reconnect", "late"].find(change) + 1) + 5000)
		var late: Dictionary = _reads(peer).filter(func(f: Dictionary) -> bool: return f.agent_key == key)[0]
		var lead: Dictionary = agents[key]
		match change:
			"turn": lead.changedAt += 1000
			"terminal": lead.terminalId = "reused"
			"away": lead.freshness = "away"
			"reconnect": session.link.receive({"v":1, "type":"link.state", "state":"reconnecting"})
			"late": session.link.receive({"v":1, "type":"desk.preview", "id":"stranger", "agent_key":key, "text":"Forged", "command":""})
		snapshot.rev += 1
		session.mirror.apply(snapshot)
		check((screen.text == "Old update") == (change in ["turn", "late"]), "%s: retain only for this occupant" % change)
		check(screen.command == "" or change == "late", "%s: clear the previous command" % change)
		_reply(session, late, "Late update", "git status")
		check(screen.text != "Late update" or change == "late", "%s: discard a reply that was in flight" % change)
		check(change != "late" or screen.text == "Late update", "an unrelated ID cannot paint, the live one can")
		lead.merge(_lead(0), true)
		session.link.receive({"v":1, "type":"link.state", "state":"connected"})
		snapshot.rev += 1
		session.mirror.apply(snapshot)

	# Another floor reuses the same physical desk.
	peer.frames.clear()
	binder._poll_previews(900_000)
	var request: Dictionary = _reads(peer).filter(func(f: Dictionary) -> bool: return f.agent_key == key)[0]
	var west := _lead(9).merged({"key":"conv:west:9", "machineId":"west"}, true)
	agents[west.key] = west
	snapshot.machines = {"pc":MACHINE, "west":MACHINE}
	snapshot.rev += 1
	session.mirror.apply(snapshot)
	binder.travel(2)
	_reply(session, request, "Floor one update")
	for station in binder.stations:
		check(station.screen.text != "Floor one update", "a reply never follows the desk to another floor")

	# The link must be up to ask at all.
	peer.frames.clear()
	session.link.state = SessionState.Link.State.RECONNECTING
	binder._poll_previews(990_000)
	check(_reads(peer).is_empty(), "no reads without a live link")
	var room: Node = parts[3]
	room.free() # Also frees the session added to it.


func test_watch_only_codex_keeps_the_reply_across_turns_but_not_sessions() -> void:
	var parts := _setup()
	var session: SessionState = parts[0]
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var camera: Camera3D = parts[4]
	var key := "term:pc:pane0"
	var lead := _lead(0).merged({"key":key, "keyKind":"term", "target":null, "attention":"done",
		"previewStamp":"first", "previewRevision":7, "finish":{"epoch":"one", "id":1}}, true)
	var snapshot := {"v":1, "type":"world.snapshot", "rev":2, "agents":{key:lead},
		"machines":{"pc":MACHINE.merged({"drive":false}, true)}}
	peer.deliver(snapshot)
	_stand_at(camera, binder.desk_for_agent(key))
	var screen: Idle = binder.stations[binder.seating.location(key).y - 1].screen
	var tick := 10000
	for field: String in ["previewRevision", "attention", "finish", "pendingPrompt", "previewStamp", "refusal"]:
		peer.frames.clear()
		binder._poll_previews(tick)
		var request: Dictionary = _reads(peer)[0]
		check(str(request.agent_key) == key, "the unbound lead is readable without drive")
		peer.deliver({"v":1, "type":"desk.preview", "id":request.id,
			"agent_key":key, "text":"The fix is ready.", "command":"3 tool calls"})
		check(screen.text == "The fix is ready." and screen.command == "3 tool calls", "show answer and tool count at rest")
		peer.frames.clear()
		binder._poll_previews(tick + 3500)
		var pending: Dictionary = _reads(peer)[0]
		match field:
			"previewRevision": lead.previewRevision += 1
			"previewStamp": lead.previewStamp = "replacement"
			"attention": lead.attention = "idle"
			"finish": lead.finish.id += 1
			"pendingPrompt": lead.pendingPrompt = true
			"refusal": lead.refusal = {"code":"unconfirmed"}
		snapshot.rev += 1
		peer.deliver(snapshot)
		_reply(session, pending, "Late reply", "git diff")
		var expected := "" if field in ["previewStamp", "refusal"] else "The fix is ready."
		check(screen.text == expected and screen.command == "", field + ": discard pending reads and stale actions")
		if expected:
			peer.frames.clear()
			binder._poll_previews(tick + 7000)
			_reply(session, _reads(peer)[0], "")
			check(screen.text == expected, field + ": empty visible refresh while typing keeps the reply")
		tick += 10000
	peer.frames.clear()
	binder._poll_previews(tick)
	check(_reads(peer).is_empty(), "never request a refused desk")
	var room: Node = parts[3]
	room.free()


func test_native_reply_survives_walking_away_but_not_a_history_change() -> void:
	var parts := _setup()
	var session: SessionState = parts[0]
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var camera: Camera3D = parts[4]
	var key := "term:pc:pane0"
	var lead := _lead(0).merged({"key":key, "target":null, "agentKind":"agy"}, true)
	var snapshot := {"v":1, "type":"world.snapshot", "rev":2, "agents":{key:lead}, "machines":{"pc":MACHINE}}
	peer.deliver(snapshot)
	_stand_at(camera, binder.desk_for_agent(key))
	var screen: Idle = binder.stations[binder.seating.location(key).y - 1].screen
	var tick := 10000
	for step: Array in [
		["a", "First answer", "git status", "First answer"],
		["a", "", "Read file", "First answer"],
		["a", "", "", "First answer"],
		["a", "", "", "First answer"],
		["a", "", "Web search", "First answer"],
		["a", "New answer", "", "New answer"],
		["b", "", "Edit file", "Plan step 0"],
		["b", "Other answer", "Read file", "Other answer"],
	]:
		peer.frames.clear()
		binder._poll_previews(tick)
		peer.deliver({"v":1, "type":"desk.preview", "id":_reads(peer)[0].id, "agent_key":key,
			"conversation":str(step[0]).repeat(64), "text":step[1], "command":step[2]})
		check(screen.text == str(step[3]) and screen.command == str(step[2]), "reply and action after %s" % [step])
		tick += 3500
	peer.frames.clear()
	binder._poll_previews(tick)
	var pending := _reads(peer)[0]
	camera.global_position += Vector3.UP * 30
	peer.frames.clear()
	tick += 3_600_000
	binder._poll_previews(tick)
	check(_reads(peer).is_empty(), "no reads while away")
	check(screen.text == "Other answer" and screen.command == "", "only the tool expires while away")
	peer.deliver({"v":1, "type":"desk.preview", "id":pending.id, "agent_key":key,
		"conversation":"b".repeat(64), "text":"Late answer", "command":"git diff"})
	check(screen.text == "Other answer" and screen.command == "", "expired read cannot replace the reply")

	_stand_at(camera, binder.desk_for_agent(key))
	for text: String in ["", "Fresh answer"]:
		peer.frames.clear()
		tick += 3000
		binder._poll_previews(tick)
		check(screen.text == "Other answer", "the last reply is visible before refresh completes")
		peer.deliver({"v":1, "type":"desk.preview", "id":_reads(peer)[0].id, "agent_key":key,
			"conversation":"b".repeat(64), "text":text, "command":""})
	check(screen.text == "Fresh answer", "new text replaces the retained reply")
	peer.frames.clear()
	binder._poll_previews(tick + 3000)
	_reply(session, _reads(peer)[0], "")
	check(screen.text == "Plan step 0", "losing the conversation tag clears the reply")
	var room: Node = parts[3]
	room.free()


func test_seated_desk_is_not_previewed() -> void:
	var parts := _setup()
	var session: SessionState = parts[0]
	var peer: Peer = parts[1]
	var binder: Binder = parts[2]
	var camera: Camera3D = parts[4]
	var key := "conv:pc:0"
	_stand_at(camera, binder.desk_for_agent(key))
	session.focus(key)
	peer.frames.clear()
	binder._poll_previews(10_000)
	check(not _reads(peer).any(func(f: Dictionary) -> bool: return f.agent_key == key), "the live terminal needs no preview")
	check(not peer.frames.any(func(f: Dictionary) -> bool: return f.get("type") in ["seen.share", "terminal.attach"]),
		"previews never attach or mark finishes seen")
	var room: Node = parts[3]
	room.free() # Also frees the session added to it.
