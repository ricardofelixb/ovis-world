extends "res://tests/interaction/desktop_case.gd"

const Comfort = preload("res://core/settings/comfort.gd")
const DismissCard = preload("res://core/interaction/dismiss_card.gd")
const StartingFloor = preload("res://core/arrival/starting_floor.gd")

var root: Window
var session: SessionState
var peer: Peer
var loader: Loader
var card: Card
var cues: Array[String] = []
var _saved: Array = []
var _cfg_path := ""
var _start_path := ""


func _mount() -> void:
	root = (Engine.get_main_loop() as SceneTree).root
	session = root.get_node("Session") as SessionState
	_cfg_path = "user://hide-machines-int-%d.cfg" % Time.get_ticks_usec()
	_start_path = "user://hide-machines-start-%d.json" % Time.get_ticks_usec()
	_saved = [session.link, session.mirror, session.comfort, session.reduced_motion, root.size]
	root.size = Vector2i(1280, 720)
	session.comfort = Comfort.new(_cfg_path)
	peer = Peer.new()
	peer.mirror = session.mirror
	peer.state = Peer.State.READY
	peer.host_state = "connected"
	session.link = peer
	session.reduced_motion = true
	loader = Loader.new()
	root.add_child(loader)
	card = Card.new()
	card.hide()
	root.add_child(card)
	loader.switch_to(&"meridian")
	loader.binder.seating.configure("")
	controls = Desktop.new()
	loader.world.add_child(controls)
	controls.setup(loader.world, loader.user, card, loader.binder)
	controls.set_physics_process(false)
	cues.clear()
	controls.audio.cue_played.connect(func(stem: String, _text: String) -> void: cues.append(stem))
	peer.receive({
		"v": 1,
		"type": "world.snapshot",
		"rev": 1,
		"machines": {
			"m1": {"id": "m1", "name": "Sky", "state": "connected", "freshness": "live", "drive": true},
			"m2": {"id": "m2", "name": "West", "state": "connected", "freshness": "live", "drive": true},
		},
		"agents": {
			"a": {"key": "a", "label": "Atlas", "machineId": "m1", "workspaceId": "w1", "workspaceLabel": "Garden",
				"paneId": "p1", "terminalId": "t1", "agentKind": "pi", "freshness": "live", "attention": "waiting", "needsYou": true},
			"c": {"key": "c", "label": "Cobalt", "machineId": "m1", "workspaceId": "w1", "workspaceLabel": "Garden",
				"paneId": "p3", "terminalId": "t3", "agentKind": "pi", "freshness": "live", "attention": "working"},
			"b": {"key": "b", "label": "Beryl", "machineId": "m2", "workspaceId": "w2", "workspaceLabel": "Orchard",
				"paneId": "p2", "terminalId": "t2", "agentKind": "pi", "freshness": "live", "attention": "working"},
		},
	})
	for _i in 240:
		controls.advance(1.0 / 60.0)
	check(controls.lift.done and loader.binder.floors.size() == 2, "two floors ready after arrival")


func _teardown() -> void:
	if controls:
		controls.free()
	card.free()
	loader.free()
	session.link = _saved[0]
	session.mirror = _saved[1]
	session.comfort = _saved[2]
	session.reduced_motion = _saved[3]
	root.size = _saved[4]
	session.mirror.apply({"type": "world.snapshot", "rev": session.mirror.rev + 1, "machines": {}, "agents": {}})
	for path: String in [_cfg_path, _start_path]:
		if not path.is_empty() and FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)


func _sit(key: String) -> void:
	controls._goal = controls._people[key]
	controls.pointer.select(controls._goal)
	controls._arrived()
	peer.received.emit({"type": "terminal.state", "agent_key": key, "ready": true, "input_id": "grant"})
	check(controls.walk.seated and session.focused_agent_key == key, "seated at %s" % key)


func test_hiding_machine_removes_floors_search_overview_relocates_seated_and_mutes_audio() -> void:
	_mount()
	_sit("a")
	cues.clear()

	# Hide m1 while seated at Atlas on m1's floor.
	session.comfort.set_machine_hidden("m1", true)
	check(not controls.walk.seated and session.focused_agent_key.is_empty(), "hiding current floor unseats and departs focused agent")
	check(loader.binder.floors.size() == 1 and loader.binder.floors[0].machine == "West", "only visible machine keeps a floor")
	check(loader.binder.current_floor == 1 and loader.binder.seating.floor_machine(1) == "m2", "player relocated to visible floor")
	check(loader.binder.board.header == "NEED YOU 0", "operations board excludes hidden machine requests")
	check(not DismissCard.can_dismiss_agent(session, "a"), "hidden machine agent cannot be dismissed")

	# Search palette excludes hidden machine agents.
	controls._open_agents()
	controls.palette.search.text = "Atlas"
	controls.palette.search.text_changed.emit("Atlas")
	check(controls.palette.rows.is_empty(), "hidden agent excluded from search")
	controls.palette.search.text = "Beryl"
	controls.palette.search.text_changed.emit("Beryl")
	var found := false
	for row: Dictionary in controls.palette.rows:
		if row.get("key") == "b":
			found = true
	check(found, "visible agent still found in search")
	controls.palette.close()

	# Floor picker only lists visible floors.
	controls._open_floors()
	check(controls.picker._floors.size() == 1 and controls.picker._floors[0].machine == "West", "floor picker lists only visible floors")
	controls.picker.close()

	# Audio stays silent on hidden machine patches.
	var c_row: Dictionary = session.mirror.agents["c"]
	peer.receive({
		"v": 1,
		"type": "world.patch",
		"baseRev": 1,
		"rev": 2,
		"ops": [{"op": "put", "collection": "agents", "key": "c",
			"value": c_row.merged({"needsYou": true, "pendingPrompt": true}, true)}],
	})
	check(cues.is_empty(), "hidden machine alerts play no audio cues")

	# Hide remaining machine -> empty floor with no drive/agents.
	session.comfort.set_machine_hidden("m2", true)
	check(loader.binder.floors.size() == 1 and loader.binder.seating.floor_machine(1).is_empty(), "hiding all machines leaves one empty floor")
	check(not loader.binder.floors[0].can_drive and controls._people.is_empty(), "empty floor has no agents or drive actions")

	# Unhide both -> floors and agents return cleanly.
	session.comfort.set_machine_hidden("m1", false)
	session.comfort.set_machine_hidden("m2", false)
	check(loader.binder.floors.size() == 2, "unhiding restores both floors")
	check(loader.binder.seating.location("a").x >= 1 and loader.binder.seating.location("b").x >= 1, "agents reseat on unhide")
	_teardown()


func test_starting_floor_skips_hidden_machine_without_losing_star() -> void:
	_mount()
	var pref := StartingFloor.new(loader.binder.seating, _start_path)
	var west_floor := loader.binder.seating.machine_floor("m2", 1)
	check(west_floor >= 1 and pref.toggle(west_floor), "star West floor")
	session.comfort.set_machine_hidden("m2", true)
	check(pref.resolve(true) == 0, "hidden starting floor does not resolve while hidden")
	session.comfort.set_machine_hidden("m2", false)
	check(pref.resolve(true) == loader.binder.seating.machine_floor("m2", 1), "unhiding restores saved starting floor star")
	_teardown()
