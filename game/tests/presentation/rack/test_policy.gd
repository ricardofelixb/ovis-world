extends "res://tests/case.gd"

const Loader = preload("res://core/world_loader.gd")
const SessionState = preload("res://core/session.gd")


func test_rack_and_observation_boundary() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var session := root.get_node("Session") as SessionState
	var loader := Loader.new()
	root.add_child(loader)
	loader.switch_to(&"testbench")
	var binder := loader.binder
	var agents := {"a":{"key":"a", "label":"Ada", "machineId":"m", "attention":"working"},
		"b":{"key":"b", "label":"Bee", "machineId":"m", "attention":"working", "parentKey":"a"}}
	session.mirror.apply({"type":"world.snapshot", "rev":1, "machines":{}, "agents":agents})
	check(binder.rack.units == 1, "only working helpers light the rack")
	var cues := binder.stations[0].cues
	binder.output("a", 100, Color.RED)
	check(cues.intensity == 0, "ignore unfocused output")
	session.focus("a")
	binder.output("b", 120, Color.RED)
	check(cues.intensity == 0, "ignore another pane")
	binder.output("a", 100, Color.RED)
	check(cues.intensity > 0, "real bytes drive typing")
	loader.user.position.z = 9
	binder.output("a", 100, Color.RED)
	check(cues.intensity == 0 and session.focused_agent_key.is_empty(), "stop distant watch")
	session.focus("a")
	check(session.focused_agent_key.is_empty(), "reject focus before a distant watch or receipt starts")
	session.mirror.apply({"type":"world.snapshot", "rev":2, "machines":{}, "agents":{}})
	check(binder.rack.units == 0, "helpers left")
	loader.free()
