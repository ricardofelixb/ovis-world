extends "res://tests/case.gd"

const Speaker = preload("res://core/voice/speaker.gd")
const MS := 48 # bytes of mono s16 at 24 kHz


func _packet(id: int, seq: int, pcm: PackedByteArray) -> PackedByteArray:
	var packet := PackedByteArray()
	packet.resize(16)
	packet.encode_u32(0, 1)
	packet.encode_u32(4, id)
	packet.encode_u32(8, seq)
	packet.encode_u32(12, 2)
	return packet + pcm


func test_first_sentence_keeps_quiet_onset_and_pauses_across_packets() -> void:
	var speaker := Speaker.new()
	var frame := {"sentence_id":7, "text":"First.", "final":false, "more":true}
	speaker.sentence(frame)
	var item := speaker.queue[0]
	var preview := Speaker.Sentence.new()
	preview.id = 7
	var pcm := PackedByteArray()
	pcm.resize(500 * MS)
	pcm.encode_s16(4 * MS, 31) # Brief synthesizer startup transient.
	pcm.encode_s16(95 * MS, -4)
	pcm.encode_s16(140 * MS, -11) # Quiet attack, well below the mouth threshold.
	pcm.encode_s16(250 * MS, 1800)
	pcm.encode_s16(485 * MS, 2000)
	var first := _packet(7, 0, pcm.slice(0, 140 * MS - 2))
	speaker.chunk(first)
	preview.chunk(first)
	check(item.cursor == 0 and item.data.size() < 120 * MS, "bound pending preroll before final")
	var next := _packet(7, 1, pcm.slice(140 * MS - 2, 140 * MS + 2))
	speaker.chunk(next.slice(0, -1))
	speaker.chunk(_packet(7, 2, pcm))
	speaker.chunk(_packet(8, 1, pcm))
	check(item.seq == 1, "odd, out-of-order and foreign PCM cannot decide the onset")
	speaker.chunk(next)
	preview.chunk(next)
	check(item.data == pcm.slice(40 * MS, 140 * MS + 2), "keep one mixer burst when the packet ends at onset")
	var tail := _packet(7, 2, pcm.slice(140 * MS + 2))
	speaker.chunk(tail)
	preview.chunk(tail)
	check(preview.data == pcm, "previews retain every sample")
	check(item.data == pcm.slice(40 * MS) and item.cursor == 0, "caption and mouth start at the retained PCM")
	frame.final = true
	speaker.sentence(frame)
	speaker.chunk(_packet(7, 3, pcm))
	check(item.data == pcm.slice(40 * MS), "no late PCM after final")
	speaker.queue.pop_front() # Playback can drain before the next header arrives.
	speaker.sentence({"sentence_id":8, "text":"Second.", "final":false})
	speaker.chunk(_packet(8, 0, pcm))
	check(speaker.queue[0].data == pcm, "later sentences retain their spacing")
	speaker.sentence({"sentence_id":8, "text":"Second.", "final":true})
	speaker.sentence({"sentence_id":9, "text":"Next reply.", "final":false})
	speaker.chunk(_packet(9, 0, pcm))
	check(speaker.queue[-1].data == pcm.slice(80 * MS), "a full packet needs only 60 ms before the quiet onset")
	speaker.free()


func test_silent_lead_in_releases_on_final_or_either_limit() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var eye := Camera3D.new()
	tree.root.add_child(eye)
	var actor := Node3D.new()
	tree.root.add_child(actor)
	var silence := PackedByteArray()
	silence.resize(600 * MS)
	for reason: String in ["final", "trim cap", "slow stream", "quiet onset"]:
		var speaker := Speaker.new()
		tree.root.add_child(speaker)
		speaker.mount()
		speaker.roaming_source = weakref(actor)
		var frame := {"sentence_id":1, "text":"Test.", "final":false, "more":true}
		speaker.sentence(frame)
		speaker.chunk(_packet(1, 0, silence.slice(0, 320 * MS)))
		speaker.interrupt()
		frame.sentence_id = 2
		speaker.sentence(frame)
		speaker.chunk(_packet(2, 0, silence.slice(0, 160 * MS)))
		speaker._process(0.01)
		var item := speaker.queue[0]
		check(item.cursor == 0 and item.data.size() == 100 * MS, "interrupt resets pending preroll")
		match reason:
			"final":
				frame.final = true
				speaker.sentence(frame)
				check(item.hold == 0, "silent PCM is not a missing-audio caption")
			"trim cap":
				speaker.chunk(_packet(2, 1, silence.slice(160 * MS)))
				check(item.data.size() == 200 * MS, "remove at most 400 ms even across packets")
			"quiet onset":
				speaker.chunk(_packet(2, 1, PackedByteArray([11, 0])))
		speaker._process(0.2 if reason == "slow stream" else 0.01)
		check(item.cursor > 0, "%s releases retained samples for playback" % reason)
		speaker.free()
	actor.free()
	eye.free()


func test_mouth_projects_along_actor_front_without_inheriting_scale() -> void:
	var eye := Camera3D.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(eye)
	var actor := Node3D.new()
	eye.add_child(actor)
	actor.scale = Vector3.ONE * 0.2
	var speaker := Speaker.new()
	eye.add_child(speaker)
	speaker.mount()
	speaker.roaming_source = weakref(actor)
	speaker.sentence({"sentence_id":1, "text":"Test.", "final":false})
	check(speaker.emission_angle_enabled and speaker.emission_angle_degrees == 75.0
		and speaker.emission_angle_filter_attenuation_db == -3.5, "wide, gentle mouth cone")
	for yaw: float in [0.0, PI / 2]:
		actor.rotation.y = yaw
		speaker._process(0.016)
		check((-speaker.global_basis.z).is_equal_approx(actor.global_basis.z.normalized()),
			"the emitter's -Z follows the model's +Z")
	eye.free()


func test_mouth_uses_only_the_samples_in_this_window() -> void:
	var window := PackedVector2Array()
	window.resize(480)
	check(Speaker.envelope(window) == Vector2.ZERO, "silence closes the jaw")
	var bands := {}
	for hz: int in [200, 650, 1400, 3400]:
		for i in window.size():
			window[i] = Vector2.ONE * 0.1 * sin(TAU * hz * i / 24000.0)
		var pose := Speaker.envelope(window)
		check(pose.x > 0.2 and pose.x <= 1, "audible energy opens the jaw")
		bands[pose.y] = true
	check(bands.size() == 4, "equal-energy tones select distinct visemes")
	window.fill(Vector2.ZERO)
	check(Speaker.envelope(window) == Vector2.ZERO, "no text-driven movement during pauses")
