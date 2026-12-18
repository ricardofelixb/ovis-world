extends SceneTree

const SessionState = preload("res://core/session.gd")
var speaker := preload("res://core/voice/speaker.gd").new()
var capture := AudioEffectCapture.new()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	assert(AudioServer.get_driver_name() == "Dummy")
	var session := root.get_node("Session") as SessionState
	var bus := AudioServer.get_bus_index("Voice")
	AudioServer.add_bus_effect(bus, capture)
	var seat := Node3D.new()
	root.add_child(seat)
	var eye := Camera3D.new()
	root.add_child(eye)
	eye.position.z = 1
	root.add_child(speaker)
	speaker.mount(seat)
	session.link.pcm.connect(speaker.chunk)
	session.link.received.connect(func(frame: Dictionary) -> void:
		if frame.type == "voice.reply.text":
			speaker.sentence(frame)
		if frame.type == "action.result":
			assert(frame.outcome == "sent")
			print("inject ", frame.confirm_id))
	session.start_desktop()
	while session.mirror.agents.is_empty():
		await process_frame
	var agent: Dictionary = session.mirror.agents.values()[0]
	session.focus(str(agent.key))
	for i in 20:
		capture.clear_buffer()
		session.link.send({"v":1, "type":"send.confirmed", "agent_key":agent.key, "target_binding":agent.target.binding,
			"text":"Sky?", "speak":true, "confirm_id":str(i)})
		var audible := false
		while not audible:
			await process_frame
			for sample in capture.get_buffer(capture.get_frames_available()):
				if sample.length() > 0.0001:
					print("sample ", roundi(Time.get_unix_time_from_system() * 1000))
					audible = true
					break
		while speaker.queue:
			await process_frame
	AudioServer.remove_bus_effect(bus, AudioServer.get_bus_effect_count(bus) - 1)
	speaker.queue_free()
	await create_timer(0.2).timeout
	quit()
