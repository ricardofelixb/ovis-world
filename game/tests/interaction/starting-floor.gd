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
	for scenario: String in ["late", "fallback", "absent", "key", "manual", "reconnect", "timeout"]:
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
		controls.advance(2.21 if scenario == "timeout" else 0.1)
		if scenario == "key":
			_press(KEY_E, JOY_BUTTON_A)
		if scenario == "reconnect":
			_state("reconnecting")
		_snapshot({"east":MACHINES.east} if scenario == "absent" else MACHINES)
		_state("connected")
		controls.advance(0.01)
		if scenario == "manual":
			controls.picker.open(1, binder.floors, true)
			_press(KEY_ENTER, JOY_BUTTON_A)
		if scenario not in ["absent", "fallback", "timeout"]:
			_snapshot(MACHINES, agents)
		controls.advance(0.3)
		var expected := 3 if scenario == "late" else (2 if scenario in ["fallback", "timeout"] else 1)
		assert(binder.current_floor == expected, scenario)
		assert(controls.lift._digits.text == "%02d" % expected, scenario)
		controls.advance(1.4)
		assert(controls.lift.done)
		var caption := controls.feedback._caption.text
		assert(("Floor %02d" % expected) in caption and ("Sky" if expected == 1 else "Orchard") in caption, caption)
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
