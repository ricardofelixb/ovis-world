extends "res://tests/interaction/audio_fixture.gd"


func _initialize() -> void:
	_render.call_deferred()


func _render() -> void:
	seed(41)
	start("idle") # Keep A in its row so finishing flips the flap instead of reordering.
	controls.set_process_input(false)
	controls.set_physics_process(false)
	room.get_node("Atmosphere").call("capture", 23.0, &"rain", true)
	for frame in 390: # 10 fps, long enough to cross every loop seam.
		controls.lift.advance(0.1)
		controls.walk.step(0.1, Vector2.ZERO)
		match frame:
			60: controls.walk.body.position = Vector3(0, 0, -1.55)
			80: update("a", {"label":"Atlas"})
			120:
				controls.walk.body.position = Vector3(5, 0, -2)
				var desk := controls._binder.desk_for_agent("a")
				controls.walk.sit(desk.get_node("focus_camera") as Camera3D, "") # No host focus request.
			220: _probe()
			330: update("a", {"needsYou":true})
			365: update("a", {"needsYou":false, "attention":"done", "finish":{"turn":1}})
		await process_frame
	assert(events == ["lift_chime", "split_flap", "split_flap", "attention_bell", "split_flap", "completion_chirp"])
	# Drain active playbacks before the movie writer shuts the mixer down.
	controls.queue_free()
	await process_frame
	await process_frame
	quit()


# A known, removable Voice signal; no microphone, speech or live host.
func _probe() -> void:
	var player := AudioStreamPlayer3D.new()
	controls.walk.eye.add_child(player)
	player.position = Vector3.FORWARD
	player.bus = &"Voice"
	var tone := AudioStreamWAV.new()
	tone.format = AudioStreamWAV.FORMAT_16_BITS
	tone.mix_rate = 48000
	var data := PackedByteArray()
	var samples := tone.mix_rate * 7
	data.resize(samples * 2)
	for i in samples:
		var fade := smoothstep(0, 2400, mini(i, samples - i))
		data.encode_s16(i * 2, roundi(5200 * fade * sin(TAU * i / 48.0)))
	tone.data = data
	player.stream = tone
	player.play()
