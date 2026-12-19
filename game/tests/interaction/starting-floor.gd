extends "res://tests/interaction/keyboard-only.gd"

const Preference = preload("res://core/arrival/starting_floor.gd")
const Peer = preload("speech-interrupt.gd").Peer
const MACHINES := {"east":{"state":"connected", "name":"Sky"}, "west":{"state":"connected", "name":"Orchard"}}
var path := "user://start-%d.json" % Time.get_ticks_usec()
var peer := Peer.new()
var agents := {}


func _snapshot(machines: Dictionary, roster := {}) -> void:
	peer.receive({"v":1, "type":"world.snapshot", "rev":peer.mirror.rev + 1, "agents":roster, "machines":machines})


func _state(state: String) -> void:
	peer.receive({"v":1, "type":"link.state", "state":state})


func _run() -> void:
	root.size = Vector2i(640, 460)
	var session := root.get_node("Session") as SessionState
	peer.mirror = session.mirror
	peer.state = Peer.State.READY
	session.link = peer
	for i in 4:
		var key := "desk%d" % i
		agents[key] = {"machineId":"west", "workspaceId":key, "label":key, "key":key, "freshness":"live"}
	var seats := Preference.Seating.new()
	seats.reconcile(agents, "", Vector2i.ZERO, MACHINES)
	assert(Preference.new(seats, path).toggle(3))
	for scenario: String in ["late", "fallback", "absent", "key", "modifier", "manual", "reconnect", "timeout", "slow_connect", "slow_walk"]:
		_state("connecting")
		_snapshot({})
		var loader := Loader.new()
		root.add_child(loader)
		var card := Card.new()
		card.hide()
		loader.add_child(card)
		loader.switch_to(&"meridian")
		var binder := loader.binder
		controls = Desktop.new()
		loader.world.add_child(controls)
		controls.picker.preference = Preference.new(binder.seating, path)
		controls.setup(loader.world, loader.user, card, binder)
		controls.set_physics_process(false)
		if scenario in ["slow_connect", "slow_walk"]:
			controls.advance(2.21)
			controls.advance(1.5)
			assert(controls.lift.done, "lift opened while still connecting")
		else:
			controls.advance(2.21 if scenario == "timeout" else 0.1)
		if scenario == "key":
			_press(KEY_E, JOY_BUTTON_A)
		elif scenario == "modifier":
			_press(KEY_META, JOY_BUTTON_INVALID)
			_click(Vector2(20, 20), MOUSE_BUTTON_LEFT)
		elif scenario == "slow_walk":
			_press(KEY_W, JOY_BUTTON_A)
		if scenario == "reconnect":
			_state("reconnecting")
		_snapshot({"east":MACHINES.east} if scenario == "absent" else MACHINES)
		_state("connected")
		controls.advance(0.01)
		if scenario == "manual":
			controls.picker.open(1, binder.floors, true)
			_press(KEY_ENTER, JOY_BUTTON_A)
		if scenario not in ["absent", "fallback", "timeout", "slow_connect", "slow_walk"]:
			_snapshot(MACHINES, agents)
		controls.advance(0.3)
		var expected := 3 if scenario in ["late", "modifier"] else (2 if scenario in ["fallback", "timeout", "slow_connect"] else 1)
		assert(binder.current_floor == expected, scenario)
		if not controls.lift.done:
			assert(controls.lift._digits.text == "%02d" % expected, scenario)
		controls.advance(1.4)
		assert(controls.lift.done)
		var caption := controls.feedback._caption.text
		var expected_machine := "Machine" if scenario == "slow_walk" else ("Sky" if expected == 1 else "Orchard")
		assert(("Floor %02d" % expected) in caption and expected_machine in caption, caption)
		binder.travel(1)
		_state("reconnecting")
		_snapshot(MACHINES, agents)
		_state("connected")
		controls.advance(0.1)
		assert(binder.current_floor == 1 and controls.picker.preference.resolve() == 3, "no redirect or rewrite")
		loader.free()
		await process_frame
		print("starting floor: ", scenario)
	DirAccess.remove_absolute(path)
	quit()
