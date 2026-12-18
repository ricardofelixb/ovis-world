extends "res://tests/case.gd"

const SessionState = preload("res://core/session.gd")
var session := SessionState.new()
var updates := preload("res://core/interaction/lead_updates.gd").new()
var alerts := []


func _start() -> void:
	(Engine.get_main_loop() as SceneTree).root.add_child(session)
	session.add_child(updates)
	updates.setup(session)
	updates.updated.connect(func(_previous: Dictionary, batch: Dictionary) -> void: alerts.append_array(batch.values()))
	session.link.state = SessionState.Link.State.READY
	_snapshot()
	session.link.receive({"v":1, "type":"link.state", "state":"connected"})


func _snapshot() -> void:
	session.link.receive({"v":1, "type":"world.snapshot", "rev":1, "machines":{}, "agents":{
		"a":{"attention":"done", "finish":{"epoch":"first", "id":1}},
		"b":{"attention":"working"}, "c":{"parentKey":"missing"}, "d":{"helper":true}}})


func _put(key: String, fields: Dictionary) -> Dictionary:
	var row: Dictionary = session.mirror.agents.get(key, {})
	return {"op":"put", "collection":"agents", "key":key, "value":row.merged(fields, true)}


func _patch(ops: Array) -> void:
	var rev := session.mirror.rev
	session.link.receive({"v":1, "type":"world.patch", "baseRev":rev, "rev":rev + 1, "ops":ops})
