extends SceneTree

const SessionState = preload("res://core/session.gd")
var speaker := preload("res://core/voice/speaker.gd").new()
var capture := AudioEffectCapture.new()
var receipt := ""
var preview := preload("res://core/settings/voice_preview.gd").new()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	assert(AudioServer.get_driver_name() == "Dummy")
	var session := root.get_node("Session") as SessionState
	var bus := AudioServer.get_bus_index("Voice")
	AudioServer.add_bus_effect(bus, capture)
	var actor := Node3D.new()
	root.add_child(actor)
	var eye := Camera3D.new()
	root.add_child(eye)
	eye.position.z = 1
	root.add_child(speaker)
	speaker.mount()
	speaker.roaming_source = weakref(actor)
	session.link.pcm.connect(speaker.chunk)
	session.link.received.connect(func(frame: Dictionary) -> void:
		if frame.type == "voice.end":
			assert(frame.error == "", str(frame.error))
			receipt = "talk-%d" % frame.clip_id
		if frame.type == "voice.reply.text" and frame.confirm_id == receipt:
			speaker.sentence(frame))
	session.start_desktop()
	while session.mirror.agents.is_empty():
		await process_frame
	var wav := FileAccess.get_file_as_bytes(OS.get_environment("QA_WAV"))
	var caps: Dictionary = session.mirror.agents.values()[0].capabilities
	while not caps.get("dictate"):
		await process_frame
		caps = session.mirror.agents.values()[0].capabilities
	for i in 20:
		capture.clear_buffer()
		var agent: Dictionary = session.mirror.agents.values()[0]
		var clip := SessionState.Link.next_clip()
		session.link.send({"v":1, "type":"talk.begin", "agent_key":agent.key,
			"stamp":agent.previewStamp, "clip_id":clip, "voice":"george"})
		session.link.clip(clip, wav)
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
	assert(session.focused_agent_key.is_empty())
	root.add_child(preview)
	preview.setup(session.link)
	var master := AudioServer.get_bus_index("Master")
	AudioServer.add_bus_effect(master, capture)
	await create_timer(0.2).timeout
	var full := await _preview_peak(session, 100)
	var quarter := await _preview_peak(session, 25)
	print("Preview peak through Master (100%, 25% voice): ", full, ", ", quarter)
	assert(full > 0.02 and is_equal_approx(quarter / full, 0.25))
	AudioServer.remove_bus_effect(master, AudioServer.get_bus_effect_count(master) - 1)
	quit()


func _preview_peak(session: SessionState, volume: int) -> float:
	session.comfort.change("voice", volume)
	session.comfort.mix()
	capture.clear_buffer()
	preview.toggle("vera")
	var peak := 0.0
	while not preview.voice.is_empty():
		await process_frame
		for sample in capture.get_buffer(capture.get_frames_available()):
			assert(is_equal_approx(sample.x, sample.y), "Settings previews stay centered")
			peak = maxf(peak, absf(sample.x))
	return peak
