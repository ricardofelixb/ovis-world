extends "res://tests/case.gd"

const Binder = preload("res://core/presentation/desk_binder.gd")
const SessionState = preload("res://core/session.gd")
const Sheep = preload("res://characters/sheep/sheep_brain.gd")
const Cast = preload("res://characters/cast/cast.gd")

class Peer extends "res://core/link/link.gd":
	var frames: Array[Dictionary] = []
	func send(frame: Dictionary) -> void:
		frames.append(frame)


func _drive(actor: Node3D) -> float:
	return (actor as Sheep).input.intensity if actor is Sheep else (actor as Cast)._typing


func test_working_around_the_room_without_terminal_activity() -> void:
	var session := SessionState.new()
	var peer := Peer.new()
	peer.state = Peer.State.READY
	peer.mirror = session.mirror
	session.link = peer
	var room := preload("res://worlds/meridian/meridian.tscn").instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(room)
	room.add_child(session)
	var binder := Binder.new()
	room.add_child(binder)
	binder.mount(session, room, "")
	var eye := Camera3D.new()
	room.add_child(eye)
	eye.make_current()
	eye.global_position = Vector3(0, 1, 20)
	const SPECIES := ["bot", "sheep", "herald", "penguin", "crab", "arch", "pi"]
	var agents := {}
	for i in 12:
		var key := "a%02d" % i
		agents[key] = {"key":key, "attention":"working", "species":SPECIES[i % SPECIES.size()]}
	var snapshot := {"type":"world.snapshot", "rev":1, "agents":agents, "machines":{}}
	session.mirror.apply(snapshot)
	_check_bursts(binder, snapshot, session)
	check(peer.frames.is_empty() and session.focused_agent_key.is_empty(), "no watch or traffic to animate")
	for station in binder.stations:
		var species: String = agents[station.key].species
		check((station.cues.actor is Sheep) == (species == "sheep"), "%s routes to the right rig" % species)
		check(station.cues.intensity == 0, "no invented measured output")
		check(station.cues._spill.visible and station.cues._spill.light_energy > 0.0 and station.cues._spill.light_energy < 0.45,
			"unfocused working desk shows subtle ambient screen glow")
	eye.global_position = binder.stations[0].desk.global_position
	_check_focus(binder, session, peer)
	for edge: String in ["pendingPrompt", "needsYou", "idle", "stale", "reduced"]:
		_transition(binder, session, snapshot, edge)
		_transition(binder, session, snapshot, "working")
	agents.clear()
	session.mirror.apply(snapshot)
	check(not binder.stations[0].cues.actor and not binder.stations[1].cues.actor and peer.frames.size() == 2, "vacancy stops both silently")
	room.free()


func _tap(actor: Node3D, delta: float) -> bool:
	if actor is Sheep:
		var sheep := actor as Sheep
		sheep.advance(delta)
		return sheep.playback.get_current_node() == &"typing" and sheep.contact.pitches[0] > .1
	(actor as Cast)._process(delta)
	var hand := actor.get_node("Hand1") as Node3D
	return hand.position.z > .29 and hand.position.y > .183


func _check_bursts(binder: Binder, snapshot: Dictionary, session: SessionState) -> void:
	var tapping := {}
	var paused := {}
	var resumed := {}
	var staggered := false
	for tick in 240:
		if tick % 15 == 0:
			session.mirror.apply(snapshot) # unrelated refreshes must not restart bursts
		binder._process(1.0 / 30)
		var typing := 0
		for station in binder.stations:
			var actor := station.cues.actor
			if _tap(actor, 1.0 / 30):
				tapping[actor] = true
			if _drive(actor) > 0:
				typing += 1
				if paused.has(actor):
					resumed[actor] = true
			elif tapping.has(actor):
				paused[actor] = true
		staggered = staggered or (typing > 0 and typing < 12)
	check(tapping.size() == 12 and resumed.size() == 12 and staggered, "all species tap, pause and resume independently")


func _check_focus(binder: Binder, session: SessionState, peer: Peer) -> void:
	var first := binder.stations[0]
	var glass := first.desk.get_node("monitor_surface") as MeshInstance3D
	var idle := glass.material_override
	check(first.cues._spill.visible and first.cues.intensity == 0, "ambient spill active before focus")
	session.focus(first.key)
	check(not first.cues._spill.visible and first.cues.intensity == 0, "focus drops ambient spill before live terminal output")
	# Mount an initial grid first; spinner repaints and scroll overwrites stay dark,
	# while genuinely appended output lights the focused desk then decays.
	peer.receive({"v": 1, "type": "desk.terminal.grid", "agent_key": first.key, "seq": 1,
		"rows": 3, "cols": 32, "runs": [[[0, "| Working on release build..."]], [], []]})
	check(not first.cues._spill.visible and first.cues.intensity == 0, "initial grid stays quiet")
	peer.receive({"v": 1, "type": "desk.terminal.rows", "agent_key": first.key, "seq": 2,
		"cols": 32, "rows": [{"index": 0, "runs": [[0, "/ Working on release build..."]]}]})
	check(not first.cues._spill.visible and first.cues.intensity == 0, "spinner repaint does not trigger focused spill")
	# Slow trickle expires older batches so 2+2+2 over 0.8s stays dark.
	peer.receive({"v": 1, "type": "desk.terminal.rows", "agent_key": first.key, "seq": 3,
		"cols": 32, "rows": [{"index": 1, "runs": [[0, "It"]]}]})
	binder._process(0.4)
	peer.receive({"v": 1, "type": "desk.terminal.rows", "agent_key": first.key, "seq": 4,
		"cols": 32, "rows": [{"index": 1, "runs": [[0, "It is"]]}]})
	binder._process(0.4)
	peer.receive({"v": 1, "type": "desk.terminal.rows", "agent_key": first.key, "seq": 5,
		"cols": 32, "rows": [{"index": 1, "runs": [[0, "It is ok"]]}]})
	check(not first.cues._spill.visible and first.cues.intensity == 0, "slow trickle expires old batches before threshold")
	binder._process(0.7)
	# Fast split tokens accumulate across frames (4 + 2 = 6) even across an unrelated mirror refresh.
	peer.receive({"v": 1, "type": "desk.terminal.rows", "agent_key": first.key, "seq": 6,
		"cols": 32, "rows": [{"index": 2, "runs": [[0, "Here"]]}]})
	check(not first.cues._spill.visible and first.cues.intensity == 0, "first 4-glyph token stays below threshold")
	session.mirror.apply({"type": "world.snapshot", "rev": 2, "agents": session.mirror.agents.duplicate(true), "machines": {}})
	binder._process(0.1)
	peer.receive({"v": 1, "type": "desk.terminal.rows", "agent_key": first.key, "seq": 7,
		"cols": 32, "rows": [{"index": 2, "runs": [[0, "Here is"]]}]})
	check(first.cues._spill.visible and first.cues.intensity > 0, "second small token accumulates past threshold")
	for _t in 10:
		binder._process(0.1)
	check(not first.cues._spill.visible and first.cues.intensity == 0, "live terminal spill decays when output stops")
	peer.receive({"v": 1, "type": "desk.terminal.rows", "agent_key": first.key, "seq": 8,
		"cols": 32, "rows": [{"index": 0, "runs": [[0, "Here is"]]}, {"index": 1, "runs": [[0, "Done."]]}]})
	check(not first.cues._spill.visible and first.cues.intensity == 0, "scrolling overwrite does not trigger focused spill")
	session.terminal_view.receive({"type":"desk.terminal.status", "message":"Synthetic"})
	binder.output(first.key, 32, Color.RED)
	for tick in 30:
		binder._process(.1)
		check(_drive(first.cues.actor) == .0625, "measured activity overrides bursts")
	check(glass.material_override != idle and first.cues._spill.visible, "focused terminal owns the glass")
	session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(glass.material_override != idle and first.cues.intensity > 0, "blur keeps terminal and measured activity live")
	check(peer.frames == [{"v":1, "type":"focus.set", "agent_key":first.key}], "blur sends no focus frame")
	session.depart()
	check(glass.material_override == idle and first.cues.intensity == 0, "explicit departure restores idle monitor")
	check(first.cues._spill.visible and first.cues._spill.light_color == first.cues.AMBIENT_SPILL, "departure restores ambient spill on working desk")
	session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)


func _transition(binder: Binder, session: SessionState, snapshot: Dictionary, edge: String) -> void:
	var agents: Dictionary = snapshot.agents
	for agent: Dictionary in agents.values():
		agent.attention = "idle" if edge == "idle" else "working"
		agent.pendingPrompt = edge == "pendingPrompt"
		agent.needsYou = edge == "needsYou"
	snapshot.needsSnapshot = edge == "stale"
	session.reduced_motion = edge == "reduced"
	session.mirror.apply(snapshot)
	binder._process(.1)
	for station in binder.stations:
		check((_drive(station.cues.actor) > 0) == (edge == "working"), "hand motion: " + edge)
		if edge in ["pendingPrompt", "needsYou", "idle", "stale"]:
			check(not station.cues._spill.visible, "ambient screen glow turns off on " + edge)
		elif edge == "reduced":
			check(station.cues._spill.visible and is_equal_approx(station.cues._spill.light_energy, 0.20),
				"reduced motion holds ambient screen glow steady")
