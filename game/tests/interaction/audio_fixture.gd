extends SceneTree

const SessionState = preload("res://core/session.gd")
const Desktop = preload("res://core/interaction/desktop.gd")
var session: SessionState
var controls: Desktop
var room: Node3D
var events: Array[String] = []


func start(b_attention := "working") -> void:
	session = root.get_node("Session") as SessionState
	var peer := preload("speech-interrupt.gd").Peer.new()
	peer.mirror = session.mirror
	peer.received.connect(session._terminal_frame)
	session.link = peer
	# Occupy the launch slot without mounting a launcher or opening a host.
	session._launcher = SessionState.Launcher.new()
	var main := preload("res://main.tscn").instantiate()
	root.add_child(main)
	session._launcher.free()
	room = main.get_node("WorldLoader").get("world")
	for child in room.get_children():
		if child is Desktop:
			controls = child
	assert(controls, "need Meridian startup with the desktop and desk binder")
	var sound := controls.get_node("AudioDirector")
	sound.connect("cue_played", func(cue: String, text: String) -> void:
		events.append(cue)
		print("cue ", cue, " ", text))
	session.link.state = SessionState.Link.State.READY
	session.link.receive({"v":1, "type":"link.state", "state":"connected"})
	session.link.receive({"v":1, "type":"world.snapshot", "rev":1, "machines":{}, "agents":{
		"a":{"key":"a", "label":"A", "attention":"working"},
		"b":{"key":"b", "label":"B", "attention":b_attention, "species":"crab"}}})


func update(key: String, fields: Dictionary) -> void:
	var agent: Dictionary = session.mirror.agents[key]
	var rev := session.mirror.rev
	session.link.receive({"v":1, "type":"world.patch", "baseRev":rev, "rev":rev + 1, "ops":[
		{"op":"put", "collection":"agents", "key":key, "value":agent.merged(fields, true)}]})
