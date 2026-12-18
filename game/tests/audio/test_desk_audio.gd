extends "res://tests/case.gd"

const SessionState = preload("res://core/session.gd")
var session := SessionState.new()
var sound := preload("res://core/audio/audio_director.gd").new()
var room := preload("res://worlds/testbench/testbench.tscn").instantiate() as Node3D
var desks: Dictionary[String, Node3D] = {}
var cues: Array[String] = []
var captions: Array[String] = []


func _start() -> void:
	(Engine.get_main_loop() as SceneTree).root.add_child(room)
	room.add_child(session)
	room.add_child(sound)
	var board := preload("res://core/presentation/operations_board.gd").new()
	room.add_child(board)
	sound.mount(room, sound.Weather.new(41), sound.TimeOfDay.new())
	sound.bind_events(session, board, captions.append)
	sound.cue_played.connect(func(stem: String, _text: String) -> void: cues.append(stem))
	sound.desk_for_agent = func(key: String) -> Variant: return desks.get(key)
	for key: String in ["a", "helper"]:
		var desk := Node3D.new()
		room.add_child(desk)
		desk.position = Vector3(4, 0, -3) if key == "a" else Vector3(-9, 0, 5)
		desks[key] = desk
	session.link.state = SessionState.Link.State.READY
	session.link.receive({"v":1, "type":"link.state", "state":"connected"})
	session.link.receive({"v":1, "type":"world.snapshot", "rev":1, "machines":{}, "agents":{
		"a":{"attention":"working"}, "helper":{"attention":"working", "parentKey":"a"},
		"away":{"attention":"working", "species":"crab"}}})


func _put(key: String, fields: Dictionary) -> Dictionary:
	var agent: Dictionary = session.mirror.agents[key]
	return {"op":"put", "collection":"agents", "key":key, "value":agent.merged(fields, true)}


func _patch(ops: Array) -> void:
	var rev := session.mirror.rev
	session.link.receive({"v":1, "type":"world.patch", "baseRev":rev, "rev":rev + 1, "ops":ops})


func _positions(stem: String) -> Array[Vector3]:
	var positions: Array[Vector3] = []
	var source := sound.get_node(stem) as AudioStreamPlayer3D
	for voice: AudioStreamPlayer3D in sound.find_children("*", "AudioStreamPlayer3D", false, false):
		if voice.stream == source.stream:
			positions.append(voice.global_position)
	return positions


func test_simultaneous_cues_use_each_desk_and_only_caption_off_floor() -> void:
	_start()
	sound.position.x = 2
	_patch([_put("a", {"needsYou":true}), _put("away", {"needsYou":true}), _put("helper", {"needsYou":true})])
	check(cues == ["attention_bell", "attention_bell"], "only two desks on this floor")
	check(captions.count("[bell] Crab needs you") == 1, "keep off-floor attention caption")
	var bells := _positions("attention_bell")
	check(desks.a.global_position + Vector3.UP in bells, "lead bell at its desk")
	check(desks.helper.global_position + Vector3.UP in bells, "helper bell must not move the lead bell")
	desks.helper.position.x += 10
	var done := {"needsYou":false, "attention":"done"}
	_patch([_put("helper", done), _put("away", done)])
	check(cues.count("completion_chirp") == 1, "no off-floor chirp")
	check(captions.count("[chirp] Crab finished") == 1, "keep off-floor completion caption")
	check(desks.helper.global_position + Vector3.UP in _positions("completion_chirp"), "use the new desk position")
	room.free()


func _terminal_output(key: String, seq: int) -> void:
	session.focused_agent_key = key
	session.desk_agent_key = key
	var blank := []
	var output := []
	for glyph in "New results arrived":
		var cell := {"text":"", "width":1, "fg":null, "bg":null, "flags":0}
		blank.append(cell)
		output.append(cell.merged({"text":glyph}, true))
	session.link.receive({"v":1, "type":"desk.terminal.grid", "agent_key":key, "seq":seq,
		"rows":1, "cols":blank.size(), "cells":blank})
	session.link.receive({"v":1, "type":"desk.terminal.rows", "agent_key":key, "seq":seq + 1,
		"rows":[{"index":0, "cells":output}]})


func test_terminal_strokes_follow_the_focused_helper_on_this_floor_only() -> void:
	_start()
	_terminal_output("away", 1)
	check(cues.is_empty() and captions.is_empty(), "off-floor typing is silent")
	cues.clear()
	_terminal_output("helper", 3)
	check(cues.size() == 1 and cues[0].begins_with("key_"), "only the helper typed here")
	if cues:
		check(desks.helper.global_position + Vector3.UP in _positions(cues[-1]), "helper stroke position")
	cues.clear()
	_patch([_put("helper", {"attention":"idle"})])
	_terminal_output("helper", 5)
	check(cues.is_empty(), "idle output is silent")
	room.free()


func test_only_final_live_transitions_in_a_patch_sound_once() -> void:
	_start()
	_patch([_put("a", {"freshness":"stale", "needsYou":true})])
	_patch([_put("a", {"freshness":"live", "needsYou":false})])
	check(cues.is_empty() and captions.is_empty(), "snapshot and stale changes are silent")
	var done := _put("helper", {"attention":"done"})
	_patch([done, done, _put("a", {"needsYou":true}),
		{"op":"remove", "collection":"agents", "key":"a"}, _put("away", {"needsYou":true})])
	check(cues == ["completion_chirp"], "one completion despite repeated puts")
	check(captions == ["[chirp] Sheep finished", "[bell] Crab needs you"], "skip removed agents and continue")
	room.free()


func test_disappearing_desk_is_not_the_single_desk_fallback() -> void:
	_start()
	desks.a.free()
	_patch([_put("a", {"needsYou":true})])
	check(cues.is_empty() and captions == ["[bell] Sheep needs you"], "lost desk is caption-only")
	sound.desk_for_agent = Callable()
	_patch([_put("helper", {"needsYou":true})])
	check(cues == ["attention_bell"], "unset resolver keeps the mounted desk audible")
	room.free()
