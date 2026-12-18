extends SceneTree

const SessionState = preload("res://core/session.gd")
var speaker := preload("res://core/voice/speaker.gd").new()
var capture := AudioEffectCapture.new()
var desk := preload("res://core/terminal/desk_input.gd").new()
var grant := ""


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
		if frame.type == "terminal.state":
			assert(frame.ready)
			grant = frame.input_id
		if frame.type == "voice.reply.text" and frame.confirm_id == grant:
			speaker.sentence(frame))
	root.add_child(desk)
	desk.setup(session)
	desk.mic.stream = null
	session.start_desktop()
	while session.mirror.agents.is_empty():
		await process_frame
	var agent: Dictionary = session.mirror.agents.values()[0]
	session.focus(str(agent.key))
	desk.begin()
	while grant.is_empty():
		await process_frame
	for i in 20:
		capture.clear_buffer()
		for ch in "Sky?\n":
			var key := InputEventKey.new()
			key.pressed = true
			key.keycode = KEY_ENTER if ch == "\n" else KEY_NONE
			key.unicode = ch.unicode_at(0)
			desk.handle(key)
			# Give the fake host normal keystroke spacing for its pre-Enter snapshot.
			if ch != "\n":
				await create_timer(0.025).timeout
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
