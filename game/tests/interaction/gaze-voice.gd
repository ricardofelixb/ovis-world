extends "res://tests/interaction/keyboard-only.gd"

const Mic = preload("res://core/voice/mic.gd")
const Speaker = preload("res://core/voice/speaker.gd")
var capture := AudioEffectCapture.new()
var shots := OS.get_environment("GAZE_SHOTS")


func _run() -> void:
	var mode := OS.get_environment("GAZE_MODE")
	var session := root.get_node("Session") as SessionState
	if OS.get_environment("GAZE_AGENT") == "codex":
		assert(session.comfort.number("voice") == 95, "loaded legacy settings")
	assert(not session.comfort.values.has("speak_replies"))
	session.comfort.values.reduce_motion = true
	if mode == "muted-helper":
		session.comfort.change("voice", 0)
	session.comfort.favorites.assign(["george"])
	session.start_desktop()
	var loader := Loader.new()
	root.add_child(loader)
	loader.switch_to(&"meridian")
	var card := Card.new()
	card.hide()
	root.add_child(card)
	controls = Desktop.new()
	loader.world.add_child(controls)
	controls.setup(loader.world, loader.user, card, loader.binder)
	controls.set_physics_process(false)
	var key := ""
	while key.is_empty():
		for row: Dictionary in session.mirror.agents.values():
			var caps: Dictionary = row.get("capabilities", {})
			if row.get("paneId") == "p1" and caps.get("dictate"):
				key = row.key
		await process_frame
	for i in 6:
		await physics_frame
	for i in 240:
		controls.advance(1.0 / 60)
	var target: Desktop.Target = controls._people[key]
	var eye := controls.walk.eye
	loader.user.position = target.approach
	eye.look_at(target.bounds.get_center())
	controls.advance(0.016) # Acquire the target before counting dwell.
	var action := controls.feedback.find_child("Action", true, false) as Label
	controls.advance(0.15)
	assert(action.is_visible_in_tree() == (mode == "muted-helper"), "only helpers prompt at 0.15 s")
	controls.advance(0.45)
	assert(controls._action_target() == target)
	assert(action.is_visible_in_tree() == (mode == "muted-helper"), "only helpers prompt at the desk approach")
	var hint := controls.feedback.find_child("Secondary", true, false) as Label
	var silent := mode == "no-engine"
	assert(session.mirror.agents[key].agentKind == OS.get_environment("GAZE_AGENT"))
	assert(not hint or not hint.is_visible_in_tree(), "gaze shows no secondary hint")
	if silent:
		_press(KEY_V, JOY_BUTTON_INVALID)
		var notice := controls.get_node("GazeVoice/VoiceStatus") as Label
		assert(notice.visible and "Settings → Voices" in notice.text, "V says how to turn voices on")
		assert(not (controls.gaze_voice.get_node("Mic") as Mic).recording)
		quit()
		return
	assert(session.mirror.agents[key].target == null and not session.mirror.agents[key].capabilities.send)
	await _shot("gaze")
	var talk := controls.gaze_voice
	var status := talk.get_node("VoiceStatus") as Label
	var mic := talk.get_node("Mic") as Mic
	var speaker := talk.get_node("Speaker") as Speaker
	mic.stream = null
	if mode == "muted-helper":
		assert(target.miniature and session.mirror.agents[key].helper)
		assert(session.comfort.remap("talk", KEY_T))
		_press(KEY_V, JOY_BUTTON_INVALID)
		assert(not mic.recording)
		_press(KEY_T, JOY_BUTTON_INVALID)
		assert(mic.recording and "T send" in status.text)
		_feed(mic)
		_press(KEY_T, JOY_BUTTON_INVALID)
		while not status.text.begins_with("Sent to"):
			await process_frame
			assert(walk_is_free(session))
		assert(not speaker.playing)
		quit()
		return

	_press(KEY_TAB, JOY_BUTTON_INVALID)
	assert(controls.pointer.current == target and action.is_visible_in_tree(), "Tab prompts immediately up close")
	await _shot("tab")
	# Voice follows the reticle even when Tab leaves an agent selected.
	eye.look_at(eye.global_position + Vector3.UP + Vector3.FORWARD)
	_press(KEY_V, JOY_BUTTON_INVALID)
	assert(not mic.recording)
	eye.look_at(target.bounds.get_center())
	for cancel: String in ["escape", "blur", "empty", "menu", "timeout"]:
		_press(KEY_V, JOY_BUTTON_INVALID)
		assert(mic.recording and "V send" in status.text and "Esc cancel" in status.text)
		if cancel != "empty":
			_feed(mic)
		match cancel:
			"escape": _press(KEY_ESCAPE, JOY_BUTTON_INVALID)
			"blur":
				root.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
				root.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
			"empty": _press(KEY_V, JOY_BUTTON_INVALID)
			"menu":
				card.show()
				_press(KEY_V, JOY_BUTTON_INVALID)
				card.hide()
			"timeout":
				var silence := PackedVector2Array()
				silence.resize(Mic.LIMIT - mic.samples)
				mic.feed(silence, Mic.RATE)
				# The input event can arrive before the next audio process tick.
				_press(KEY_V, JOY_BUTTON_INVALID)
		assert(not mic.recording and not card.visible)
		await process_frame

	_press(KEY_V, JOY_BUTTON_INVALID)
	assert(mic.recording)
	var echo := InputEventKey.new()
	echo.keycode = KEY_V
	echo.pressed = true
	echo.echo = true
	root.push_input(echo)
	assert(mic.recording)
	await _shot("listening")
	_feed(mic)
	eye.look_at(eye.global_position + Vector3.UP + Vector3.FORWARD)
	var start := loader.user.position
	_hold(KEY_A, JOY_AXIS_LEFT_X, 40)
	assert(loader.user.position.distance_to(start) > 0.2 and walk_is_free(session))
	var bus := AudioServer.get_bus_index("Voice")
	AudioServer.add_bus_effect(bus, capture)
	_press(KEY_V, JOY_BUTTON_INVALID)
	assert(not mic.recording and "Transcribing" in status.text)
	var audible := false
	var sent_at := 0
	while not audible:
		await process_frame
		# Drive the roaming voice tick while desktop physics is disabled.
		assert(walk_is_free(session))
		talk.update(true, controls.feedback.caption_space())
		if not sent_at and status.text.begins_with("Sent to"):
			sent_at = Time.get_ticks_msec()
		for sample in capture.get_buffer(capture.get_frames_available()):
			if sample.length() > 0.001:
				audible = true
				break
	if OS.get_environment("GAZE_SLOW_REPLY") == "1":
		assert(sent_at > 0 and Time.get_ticks_msec() - sent_at >= 120000)
		print("Gaze voice played after more than two minutes of work")
	print("Gaze voice reached the Voice mix with nonzero samples")
	while speaker.queue or speaker.playing:
		await process_frame
		assert(walk_is_free(session))
	AudioServer.remove_bus_effect(bus, AudioServer.get_bus_effect_count(bus) - 1)
	loader.queue_free()
	await create_timer(0.25).timeout # Let the mixer retire the generator.
	quit()


func walk_is_free(session: SessionState) -> bool:
	return controls.walk.standing and session.focused_agent_key.is_empty() and session.desk_agent_key.is_empty() \
		and not controls.terminal.screen.visible and not controls.terminal.seated_panel.visible


func _feed(mic: Mic) -> void:
	var wav := FileAccess.get_file_as_bytes(OS.get_environment("GAZE_MIC_WAV"))
	assert(wav.slice(0, 4).get_string_from_ascii() == "RIFF" and wav.decode_u32(24) == 16000)
	var offset := 12
	while wav.slice(offset, offset + 4).get_string_from_ascii() != "data":
		var size := wav.decode_u32(offset + 4)
		offset += 8 + size + size % 2
		assert(offset + 8 < wav.size())
	var samples := PackedVector2Array()
	for i in range(offset + 8, offset + 8 + wav.decode_u32(offset + 4), 2):
		samples.append(Vector2.ONE * (wav.decode_s16(i) / 32768.0))
	mic.feed(samples, 16000)


func _shot(label: String) -> void:
	if shots.is_empty():
		return
	for i in 5:
		await RenderingServer.frame_post_draw
	assert(root.get_texture().get_image().save_png(shots.path_join(label + ".png")) == OK)
