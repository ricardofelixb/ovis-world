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


func test_long_silent_lead_in_trims_past_400ms_across_packets() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var eye := Camera3D.new()
	tree.root.add_child(eye)
	var actor := Node3D.new()
	tree.root.add_child(actor)
	var speaker := Speaker.new()
	tree.root.add_child(speaker)
	speaker.mount()
	speaker.roaming_source = weakref(actor)
	speaker.sentence({"sentence_id":1, "text":"Long lead-in.", "final":false})
	var pcm := PackedByteArray()
	pcm.resize(960 * MS)
	pcm.encode_s16(4 * MS, 31) # Synthesizer startup transient.
	pcm.encode_s16(750 * MS, 1200) # First speech onset at 750 ms (like azelma/george).
	pcm.encode_s16(850 * MS, 2400)
	for offset: int in [0, 240, 480, 720]:
		speaker.chunk(_packet(1, offset / 240, pcm.slice(offset * MS, (offset + 240) * MS)))
	var item := speaker.queue[0]
	check(item.data == pcm.slice(680 * MS), "trim 750 ms lead-in down to 60 ms preroll across packets")
	speaker._process(0.01)
	check(item.cursor > 0, "onset after long lead-in releases playback immediately")
	speaker.free()
	actor.free()
	eye.free()


func test_silent_lead_in_releases_on_final_or_either_limit() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var eye := Camera3D.new()
	tree.root.add_child(eye)
	var actor := Node3D.new()
	tree.root.add_child(actor)
	var silence := PackedByteArray()
	silence.resize(1000 * MS)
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
				check(item.data.size() == 200 * MS, "remove at most 800 ms even across packets")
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


func test_roaming_source_handoff_and_loss_release_the_previous_face() -> void:
	var eye := Camera3D.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(eye)
	var speaker := Speaker.new()
	eye.add_child(speaker)
	speaker.mount()
	var actor := Speaker.Cast.new()
	eye.add_child(actor)
	var helper := preload("res://core/presentation/desk_miniature.gd").new(&"penguin", "h")
	eye.add_child(helper)
	helper.pose({}, false, false, false)
	var beak := helper.get_node("Head/Mouth") as Node3D
	speaker.roaming_source = weakref(actor)
	speaker.sentence({"sentence_id":1, "text":"Test.", "final":false})
	var pcm := PackedByteArray()
	pcm.resize(200 * MS)
	for i in 4800:
		pcm.encode_s16(2 * i, roundi(6000 * sin(TAU * 300 * i / 24000)))
	speaker.chunk(_packet(1, 0, pcm))
	speaker._process(.03)
	check(actor.is_speaking(), "first source opens")
	speaker.roaming_source = weakref(helper)
	speaker._process(.03)
	check(not actor.is_speaking() and beak.rotation.x > 0, "only the new source speaks")
	eye.remove_child(helper)
	speaker._process(.03)
	check(is_zero_approx(beak.rotation.x) and speaker.queue.is_empty(), "detached source rests on loss")
	helper.free()
	eye.free()


func test_cast_turn_brings_a_side_listener_inside_the_cone() -> void:
	var actor := Speaker.Cast.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(actor)
	actor.set_reduced_motion(true)
	var speaker := Speaker.new()
	actor.add_child(speaker)
	speaker.mount()
	var listener := Vector3.BACK.rotated(Vector3.UP, deg_to_rad(85))
	speaker._position_voice(actor)
	check(rad_to_deg((-speaker.global_basis.z).angle_to(listener)) > speaker.emission_angle_degrees,
		"the side listener starts outside the cone")
	actor.set_attention(Speaker.Cast.SEAT_EYES + listener)
	speaker._position_voice(actor)
	check(actor.basis == Basis.IDENTITY and rad_to_deg((-speaker.global_basis.z).angle_to(listener)) < 62,
		"a 24 degree head turn brings the listener inside without rotating the seat")
	actor.free()


func test_miniature_cone_follows_head_nods_at_desk_scale() -> void:
	var helper := preload("res://core/presentation/desk_miniature.gd").new(&"bot", "helper")
	(Engine.get_main_loop() as SceneTree).root.add_child(helper)
	var speaker := Speaker.new()
	helper.add_child(speaker)
	var head := helper.get_node("Head") as Node3D
	for attention: String in ["working", "done"]:
		helper.pose({"attention":attention}, false, false, true)
		speaker._position_voice(helper)
		check((-speaker.global_basis.z).is_equal_approx(head.global_basis.z.normalized()),
			"the cone follows the scaled helper's %s pose" % attention)
	helper.free()


func test_sheep_cone_follows_the_solved_head_not_the_seat() -> void:
	var sheep := preload("res://characters/sheep/animated_sheep.tscn").instantiate() as Speaker.Sheep
	(Engine.get_main_loop() as SceneTree).root.add_child(sheep)
	var rig := sheep.gaze.face.get_parent() as Skeleton3D
	var speaker := Speaker.new()
	sheep.add_child(speaker)
	sheep.input.state = &"idle"
	sheep.input.user_distance = 2.0
	for side: int in [-1, 1]:
		sheep.input.user_position = Vector3(side, 0.55, 2)
		for i in 40:
			sheep.advance(0.01)
			rig.advance(0.01)
			rig.notification(Skeleton3D.NOTIFICATION_UPDATE_SKELETON)
		speaker._position_voice(sheep)
		check(-speaker.global_basis.z.x * side > 0.15, "the cone follows the sheep's sideways gaze")
	sheep.free()


func _window(tones: Array[int], amplitude := 0.1) -> PackedVector2Array:
	var window := PackedVector2Array()
	window.resize(Speaker.WINDOW)
	for hz in tones:
		for i in window.size():
			window[i] += Vector2.ONE * amplitude * sin(TAU * hz * i / 24000.0)
	return window


func test_mouth_uses_only_the_samples_in_this_window() -> void:
	var silence := Speaker.envelope(_window([]))
	check(silence.energy == 0 and silence.bands == Vector4.ZERO, "silence closes the jaw")
	for band in 4:
		var hz: int = [200, 650, 1400, 3400][band]
		var pose := Speaker.envelope(_window([hz]))
		check(pose.energy > 0.2 and pose.energy <= 1, "audible energy opens the jaw")
		check(pose.bands[band] > .9 * pose.energy, "%d Hz drives its own band" % hz)
		for other in 4:
			if other != band:
				check(pose.bands[other] < .15 * pose.energy, "reject unrelated bands")
	var mixed := Speaker.envelope(_window([350, 850, 2050, 6700]))
	for weight in 4:
		check(mixed.bands[weight] > .15, "simultaneous formants survive analysis")
	var quiet := Speaker.envelope(_window([800], .003))
	check(quiet.energy == 0 and quiet.bands == Vector4.ZERO, "no movement during pauses")


func test_mixer_burst_keeps_the_closure_between_vowels() -> void:
	var eye := Camera3D.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(eye)
	var speaker := Speaker.new()
	eye.add_child(speaker)
	speaker.mount()
	var actor := Speaker.Cast.new()
	eye.add_child(actor)
	speaker.roaming_source = weakref(actor)
	speaker.sentence({"sentence_id":1, "text":"Papa.", "final":false})
	var vowel := Speaker.envelope(_window([800], .2))
	var closure := Speaker.envelope(_window([]))
	# Simulate the mixer draining three windows before the next render tick.
	# The refill starts with the same vowel, so sampling only its head misses the dip.
	speaker._poses.assign([vowel, closure, vowel])
	var pcm := PackedByteArray()
	pcm.resize(100 * MS)
	for i in 2400:
		pcm.encode_s16(2 * i, roundi(6500 * sin(TAU * 800 * i / 24000)))
	speaker.chunk(_packet(1, 0, pcm))
	speaker._process(.06)
	var stepped := Speaker.SpeechPose.new()
	stepped.advance(vowel, .02)
	stepped.advance(closure, .02)
	stepped.advance(vowel, .02)
	check(speaker._voice.press > .1, "the middle 20 ms leaves a visible lip press")
	check(is_equal_approx(speaker._voice.opening(), stepped.opening()), "60 ms read matches three 20 ms steps")
	eye.free()


func test_mixer_catch_up_does_not_snap_the_displayed_jaw() -> void:
	var eye := Camera3D.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(eye)
	var sheep := preload("res://characters/sheep/animated_sheep.tscn").instantiate() as Speaker.Sheep
	eye.add_child(sheep)
	var speaker := Speaker.new()
	eye.add_child(speaker)
	speaker.mount()
	speaker.roaming_source = weakref(sheep)
	speaker.sentence({"sentence_id":1, "text":"Sa.", "final":false})
	var pcm := PackedByteArray()
	pcm.resize(80 * MS)
	for i in 4 * Speaker.WINDOW:
		var hz := 4000 if i < Speaker.WINDOW else 800
		pcm.encode_s16(2 * i, roundi(6500 * sin(TAU * hz * i / 24000)))
	speaker.chunk(_packet(1, 0, pcm))
	var tick := 1.0 / 60
	# Synchronous render ticks without an audio mix hold the first fricative.
	for i in 5:
		speaker._process(tick)
	var held := sheep.input.speaking_envelope
	check(held > .15 and held < .26, "the fricative holds the jaw nearly closed")
	# Restart with an empty ring to simulate all four windows consumed at once.
	speaker.stop()
	speaker.chunk(_packet(1, 1, pcm.slice(20 * MS)))
	speaker._process(tick)
	var first := sheep.input.speaking_envelope
	check(first > held and first - held < .3, "one render tick eases the burst: %.3f to %.3f" % [held, first])
	for i in 5:
		speaker._process(tick)
	check(sheep.input.speaking_envelope > .75, "the displayed jaw catches up to the vowel")
	speaker.interrupt()
	check(sheep.input.speaking_envelope == 0, "interrupt clears the displayed pose immediately")
	eye.free()


func test_articulation_blends_across_vowels_and_presses_briefly_on_a_drop() -> void:
	var voice := Speaker.envelope(_window([]))
	var back := Speaker.envelope(_window([300], .2))
	var front := Speaker.envelope(_window([2100], .2))
	var pause := Speaker.envelope(_window([]))
	voice.advance(back, .03)
	check(voice.energy > .55 and voice.energy < .7, "30 ms attack, not an instant snap")
	voice.advance(front, .03)
	check(voice.bands.x > .35 and voice.bands.z > .5 and voice.press == 0,
		"the previous vowel releases more slowly than the next attacks")
	voice.advance(pause, .02)
	check(voice.press > .25 and voice.opening() < voice.energy * .7, "fast dip closes the lips")
	voice.advance(pause, .05)
	check(voice.energy > .25 and voice.energy < .4, "70 ms release")
	for i in 30:
		voice.advance(pause, .02)
	check(voice.energy == 0 and voice.bands == Vector4.ZERO and voice.press == 0, "settle fully at rest")


func test_buffered_reply_can_change_ears_without_rewriting_speech() -> void:
	var eye := Camera3D.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(eye)
	var actor := Node3D.new()
	eye.add_child(actor)
	actor.position = Vector3.RIGHT
	var speaker := Speaker.new()
	eye.add_child(speaker)
	speaker.mount()
	speaker.roaming_source = weakref(actor)
	speaker.sentence({"sentence_id":1, "text":"Test.", "final":false})
	var pcm := PackedByteArray()
	pcm.resize(4 * Speaker.WINDOW)
	pcm.encode_s16(0, 16000)
	pcm.encode_s16(2 * (Speaker.WINDOW + 35), 16000)
	speaker.chunk(_packet(1, 0, pcm))
	speaker._process(.2)
	var frame := speaker._sample_buf[35]
	check(frame.x == frame.y and frame.x > .4, "queued samples are independent of listener pose")
	var bus := AudioServer.get_bus_index(&"Reply")
	if AudioServer.get_bus_effect_count(bus) >= 4:
		var delay := AudioServer.get_bus_effect(bus, 2) as AudioEffectDelay
		check(delay.tap1_delay_ms > .5 and delay.tap2_delay_ms == 0, "right source delays left ear")
		actor.position = Vector3.LEFT
		speaker._process(.02)
		check(delay.tap2_delay_ms > .5 and delay.tap1_delay_ms == 0, "turn flips taps without fresh audio")
		speaker.free()
		check(delay.tap1_delay_ms == 0 and delay.tap2_delay_ms == 0, "release centers the bus")
	eye.free()


func test_only_the_speaker_swivels_and_returns_to_a_rotated_desk() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var eye := Camera3D.new()
	root.add_child(eye)
	var desk := preload("res://worlds/meridian/desk/hero_desk.tscn").instantiate() as Node3D
	root.add_child(desk)
	desk.rotate_y(.65)
	var seat := desk.get_node("seat_mascot") as Node3D
	var sheep := preload("res://characters/sheep/animated_sheep.tscn").instantiate() as Speaker.Sheep
	seat.add_child(sheep)
	sheep.input.state = &"working"
	sheep.input.intensity = 1
	var cast := Speaker.Cast.new()
	seat.add_child(cast)
	cast.set_mood(&"stab")
	var helper := Speaker.DeskMiniature.new(&"penguin", "h")
	seat.add_child(helper)
	helper.pose({"attention":"working"}, false, false, false)
	var laptop := helper.get_node("Laptop") as Node3D
	var fixed := laptop.global_transform
	var speaker := Speaker.new()
	root.add_child(speaker)
	speaker.mount()
	var pcm := PackedByteArray()
	pcm.resize(160 * MS)
	pcm.encode_s16(0, 6000)
	speaker.sentence({"sentence_id":1, "text":"Test.", "final":false})
	speaker.chunk(_packet(1, 0, pcm))
	var actors: Array[Node3D] = [sheep, cast, helper]
	for actor in actors:
		eye.global_position = seat.to_global(Vector3(.03, 1, -1.5))
		speaker.roaming_source = weakref(actor)
		speaker._process(.02)
		for i in 110:
			sheep.advance(.01)
			cast._process(.01)
			helper._process(.01)
			if i == 9:
				check(actor.basis.z.normalized().z > .99, "hands release before turning")
			if i == 60:
				eye.global_position = seat.to_global(Vector3(-.03, 1, -1.5))
		check(actor.basis.z.normalized().z < -.9, "%s faces behind the seat through a pause" % actor.name)
		for other in actors:
			if actor != other:
				check(other.basis.z.normalized().z > .99, "previous speaker returns to work")
		if actor == sheep:
			check(not sheep.contact.arms[0].active and not sheep.contact.arms[1].active, "both hooves off the keyboard")
		check(fixed.is_equal_approx(laptop.global_transform), "laptop stays on the desk")
	speaker.interrupt()
	for i in 120:
		helper._process(.01)
	check(helper.basis.is_equal_approx(Basis.IDENTITY.scaled(Vector3.ONE * helper.SIZE)), "interrupt returns helper to its seat")
	speaker.free()
	desk.free()
	eye.free()


func test_speaking_cast_keeps_eye_contact_through_a_work_update() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var eye := Camera3D.new()
	root.add_child(eye)
	eye.position = Vector3(0, .65, -2)
	eye.look_at(Vector3.UP * .65)
	var actor := Speaker.Cast.new()
	root.add_child(actor)
	actor.reply.speaking = true
	var head := actor.get_node("Head") as Node3D
	for i in 120:
		actor._process(.01)
	var tilt := head.rotation.z
	actor.set_mood(&"stab")
	check(actor.basis.z.z < -.97, "work status cannot snap an active speaker to the keyboard")
	eye.rotate_y(PI)
	actor._process(.01)
	check(absf(head.rotation.z - tilt) < .02, "curious tilt eases in")
	for i in 60:
		actor._process(.01)
	check(head.rotation.z > tilt + .05, "speaker tilts when the listener turns away")
	actor.set_reduced_motion(true)
	check(actor.basis.is_equal_approx(Basis.IDENTITY), "reduced motion restores seated pose")
	actor.free()
	eye.free()


func test_long_reply_keeps_steady_eye_contact_across_gaps_and_returns_to_work() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var eye := Camera3D.new()
	root.add_child(eye)
	var desk := preload("res://worlds/meridian/desk/hero_desk.tscn").instantiate() as Node3D
	root.add_child(desk)
	var seat := desk.get_node("seat_mascot") as Node3D
	var screen := desk.get_node("monitor_surface") as Node3D
	var sheep := preload("res://characters/sheep/animated_sheep.tscn").instantiate() as Speaker.Sheep
	seat.add_child(sheep)
	sheep.input.state = &"working"
	sheep.input.intensity = 1.0
	var cast := Speaker.Cast.new()
	seat.add_child(cast)
	cast.set_mood(&"stab")
	cast.set_typing(1.0)
	var mini := Speaker.DeskMiniature.new(&"penguin", "h")
	seat.add_child(mini)
	mini.pose({"attention":"working"}, false, false, false)
	var cues := preload("res://core/presentation/desk_cues.gd").new()
	cues.actor = cast
	cues._animate = true
	cues._burst = .7
	check(cues.is_typing_burst(), "keyboard sounds before the reply")
	var cast_head := cast.get_node("Head") as Node3D
	var mini_head := mini.get_node("Head") as Node3D
	for z_side: float in [2.0, -2.0]:
		var label := "front" if z_side > 0.0 else "rear"
		eye.global_position = seat.to_global(Vector3(0, 1.0, z_side))
		sheep.reply.speaking = true
		cast.reply.speaking = true
		mini.reply.speaking = true
		var settle := 50 if z_side > 0.0 else 180
		for i in 600:
			sheep.advance(.01)
			cast._process(.01)
			mini._process(.01)
			check(not sheep.reply.glance and not cast.reply.glance and not mini.reply.glance,
				"%s reply never triggers screen glance" % label)
			check(not cues.is_typing_burst(), "%s reply suppresses typing clicks" % label)
			if i >= settle:
				var sheep_eye_local := sheep.to_local(eye.global_position)
				var screen_dist := sheep.gaze.eyes.global_position.distance_to(screen.global_position)
				check(sheep.gaze.eyes.position.distance_to(sheep_eye_local) < .12 and screen_dist > .5,
					"%s sheep eyes stay on listener, not display (tick %d)" % [label, i])
				check(sheep.gaze.head.position.y > .8,
					"%s sheep head stays up on listener (tick %d)" % [label, i])
				check(not sheep.contact.arms[0].active and not sheep.contact.arms[1].active,
					"%s sheep keeps hooves off keyboard while speaking" % label)
				check(cast_head.rotation.x < 0.0 and absf(cast_head.rotation.y) < .06
					and Vector2(cast_head.rotation.x, cast_head.rotation.y).distance_to(cast._reading) > .2,
					"%s cast keeps steady eye contact without side or screen snap (tick %d)" % [label, i])
				check(mini_head.rotation.x < .1,
					"%s miniature keeps head up on listener without display snap (tick %d)" % [label, i])
				if z_side < 0.0:
					check(sheep.basis.z.z < -.95 and cast.basis.z.z < -.95,
						"%s speakers remain turned toward listener" % label)
		# Brief 250 ms inter-sentence gap must hold engagement and eye contact steady.
		sheep.reply.speaking = false
		cast.reply.speaking = false
		mini.reply.speaking = false
		for i in 25:
			sheep.advance(.01)
			cast._process(.01)
			mini._process(.01)
			check(sheep.reply.engaged and cast.reply.engaged and mini.reply.engaged,
				"%s 250 ms gap keeps reply engaged" % label)
			check(sheep.gaze.eyes.position.y > .85 and sheep.gaze.head.position.y > .8,
				"%s sheep holds gaze through inter-sentence gap" % label)
			check(cast_head.rotation.x < 0.0 and absf(cast_head.rotation.y) < .06,
				"%s cast holds gaze through inter-sentence gap" % label)
			check(mini_head.rotation.x < .1,
				"%s miniature holds gaze through inter-sentence gap" % label)
			check(not cues.is_typing_burst(), "%s gap does not resume typing" % label)
		sheep.reply.speaking = true
		cast.reply.speaking = true
		mini.reply.speaking = true
		for i in 40:
			sheep.advance(.01)
			cast._process(.01)
			mini._process(.01)
			check(sheep.gaze.eyes.position.y > .85 and cast_head.rotation.x < 0.0 and mini_head.rotation.x < .1,
				"%s next sentence continues without dip" % label)
		# Natural finish settles smoothly back to the desk and resumes typing.
		sheep.reply.speaking = false
		cast.reply.speaking = false
		mini.reply.speaking = false
		for i in 190:
			sheep.advance(.01)
			cast._process(.01)
			mini._process(.01)
		check(not sheep.reply.engaged and not cast.reply.engaged and not mini.reply.engaged,
			"%s natural end disengages" % label)
		check(sheep.basis.is_equal_approx(Basis.IDENTITY) and cast.basis.is_equal_approx(Basis.IDENTITY)
			and mini.basis.is_equal_approx(Basis.IDENTITY.scaled(Vector3.ONE * mini.SIZE)),
			"%s natural end restores desk orientation" % label)
		check(cues.is_typing_burst(), "%s desk resumes typing after speaker settles" % label)
		var screen_aim := screen.to_local(sheep.gaze.eyes.global_position)
		check(absf(screen_aim.x) < .3 and absf(screen_aim.y) < .17 and absf(screen_aim.z) < .05,
			"%s sheep returns gaze to monitor after finishing" % label)
		check(Vector2(cast_head.rotation.x, cast_head.rotation.y).distance_to(cast._reading) < .1,
			"%s cast returns gaze to display after finishing" % label)
	# Queued back-to-back sentences keep addressing active before PCM arrives, and
	# explicit interrupt releases hold immediately so return starts without delay.
	var speaker := Speaker.new()
	root.add_child(speaker)
	speaker.mount()
	eye.global_position = seat.to_global(Vector3(0, 1.0, -2.0))
	speaker.roaming_source = weakref(cast)
	var pcm := PackedByteArray()
	pcm.resize(160 * MS)
	pcm.encode_s16(0, 6000)
	speaker.sentence({"sentence_id":1, "text":"First.", "final":false})
	speaker.chunk(_packet(1, 0, pcm))
	speaker._process(.02)
	check(cast.reply.speaking, "speaker activates addressing on first sentence")
	speaker.sentence({"sentence_id":1, "text":"First.", "final":true, "more":true})
	speaker.sentence({"sentence_id":2, "text":"Second.", "final":false})
	speaker.queue[0].cursor = speaker.queue[0].data.size()
	speaker._poses.clear()
	speaker._process(.01)
	check(speaker.queue.size() == 1 and speaker.queue[0].id == 2, "first sentence pops into queued second sentence")
	speaker._process(.01)
	check(cast.reply.speaking, "queued back-to-back sentence keeps speaking true before PCM arrives")
	for i in 140:
		cast._process(.01)
	check(cast.basis.z.z < -.95, "cast faces rear listener before interrupt")
	var yaw_before := absf(cast.reply.yaw)
	speaker.interrupt()
	cast._process(.1)
	check(absf(cast.reply.yaw) < yaw_before - .05, "interrupt drops hold and begins returning immediately")
	for i in 120:
		cast._process(.01)
	check(not cast.reply.engaged and cast.basis.is_equal_approx(Basis.IDENTITY) and cues.is_typing_burst(),
		"interrupt returns cast to desk and resumes typing")
	speaker.free()
	desk.free()
	eye.free()


func test_end_of_reply_settles_without_gaze_or_roll_twitch() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var eye := Camera3D.new()
	root.add_child(eye)
	eye.global_position = Vector3(0.4, 1.55, 1.6)
	var cast := Speaker.Cast.new()
	cast.set_species(&"arch")
	root.add_child(cast)
	cast.set_mood(&"content")
	cast._time = 1.5
	var sheep := preload("res://characters/sheep/animated_sheep.tscn").instantiate() as Speaker.Sheep
	root.add_child(sheep)
	sheep.input.state = &"idle"
	sheep.input.user_distance = 1.8
	sheep.input.user_position = eye.global_position
	var mini := Speaker.DeskMiniature.new(&"penguin", "helper")
	root.add_child(mini)
	mini.pose({"attention": "idle"}, false, false, false)
	mini._time = 0.65
	var cast_head := cast.get_node("Head") as Node3D
	var mini_head := mini.get_node("Head") as Node3D
	cast.reply.speaking = true
	sheep.reply.speaking = true
	mini.reply.speaking = true
	for i in 120:
		cast.set_attention(cast.to_local(eye.global_position))
		mini.set_attention(mini.to_local(eye.global_position), mini.global_position.distance_to(eye.global_position))
		cast._process(0.01)
		sheep.advance(0.01)
		mini._process(0.01)
	check(cast.reply.engaged and sheep.reply.engaged and mini.reply.engaged,
		"all pets engage while speaking to a front listener")
	cast.reply.speaking = false
	sheep.reply.speaking = false
	mini.reply.speaking = false
	var prev_cast_rot := cast_head.rotation
	var prev_mini_rot := mini_head.rotation
	var prev_sheep_eyes := sheep.gaze.eyes.position
	var prev_sheep_head := sheep.gaze.head.position
	var max_cast_delta := Vector3.ZERO
	var max_mini_delta := Vector3.ZERO
	var max_sheep_eyes_delta := 0.0
	var max_sheep_head_delta := 0.0
	var cast_disengaged_at := -1
	var sheep_disengaged_at := -1
	var mini_disengaged_at := -1
	var sheep_eye_local := sheep.to_local(eye.global_position)
	for i in 120:
		cast.set_attention(cast.to_local(eye.global_position))
		mini.set_attention(mini.to_local(eye.global_position), mini.global_position.distance_to(eye.global_position))
		cast._process(0.01)
		sheep.advance(0.01)
		mini._process(0.01)
		if cast_disengaged_at < 0 and not cast.reply.engaged:
			cast_disengaged_at = i
		if sheep_disengaged_at < 0 and not sheep.reply.engaged:
			sheep_disengaged_at = i
		if mini_disengaged_at < 0 and not mini.reply.engaged:
			mini_disengaged_at = i
		if cast.reply.engaged:
			check(cast.reply.focus.distance_to(cast.to_local(eye.global_position)) < 0.01,
				"cast reply focus stays on listener while settling (tick %d)" % i)
		if sheep.reply.engaged:
			check(sheep.reply.focus.distance_to(sheep_eye_local) < 0.01,
				"sheep reply focus stays on listener while settling (tick %d)" % i)
		if mini.reply.engaged:
			check(mini.reply.focus.distance_to(mini.to_local(eye.global_position)) < 0.01,
				"miniature reply focus stays on listener while settling (tick %d)" % i)
		var cast_delta := (cast_head.rotation - prev_cast_rot).abs()
		max_cast_delta = max_cast_delta.max(cast_delta)
		prev_cast_rot = cast_head.rotation
		var mini_delta := (mini_head.rotation - prev_mini_rot).abs()
		max_mini_delta = max_mini_delta.max(mini_delta)
		prev_mini_rot = mini_head.rotation
		var eyes_delta := sheep.gaze.eyes.position.distance_to(prev_sheep_eyes)
		var head_delta := sheep.gaze.head.position.distance_to(prev_sheep_head)
		max_sheep_eyes_delta = maxf(max_sheep_eyes_delta, eyes_delta)
		max_sheep_head_delta = maxf(max_sheep_head_delta, head_delta)
		prev_sheep_eyes = sheep.gaze.eyes.position
		prev_sheep_head = sheep.gaze.head.position
		check(cast_head.rotation.x < -0.15,
			"cast head never dips toward forward default during settle (tick %d, pitch=%.4f)" % [i, cast_head.rotation.x])
		check(mini_head.rotation.x < -0.22 and mini_head.rotation.y > 0.18,
			"miniature head never dips toward forward default during settle (tick %d)" % i)
		check(sheep.gaze.eyes.position.distance_to(sheep_eye_local) < 0.05
			and sheep.gaze.head.position.distance_to(sheep_eye_local) < 0.05,
			"sheep gaze never jerks toward forward default during settle (tick %d)" % i)
	check(cast_disengaged_at >= 0 and cast_disengaged_at < 80,
		"cast reply disengages within 0.8s (tick %d)" % cast_disengaged_at)
	check(sheep_disengaged_at >= 0 and sheep_disengaged_at < 80,
		"sheep reply disengages within 0.8s (tick %d)" % sheep_disengaged_at)
	check(mini_disengaged_at >= 0 and mini_disengaged_at < 80,
		"miniature reply disengages within 0.8s (tick %d)" % mini_disengaged_at)
	check(max_cast_delta.x < 0.015 and max_cast_delta.y < 0.015 and max_cast_delta.z < 0.015,
		"cast head rotation stays smooth across settle (max delta=%s)" % max_cast_delta)
	check(max_mini_delta.x < 0.015 and max_mini_delta.y < 0.015 and max_mini_delta.z < 0.015,
		"miniature head rotation stays smooth across settle (max delta=%s)" % max_mini_delta)
	check(max_sheep_eyes_delta < 0.015 and max_sheep_head_delta < 0.015,
		"sheep gaze stays smooth across settle (eyes=%.4f head=%.4f)" % [max_sheep_eyes_delta, max_sheep_head_delta])
	# Front-side listener (absf(yaw) > 0.35): reply.focus stays on the listener
	# across the entire swivel-back without flapping to (0, 0.5, 2).
	eye.global_position = Vector3(1.4, 1.55, 1.2)
	sheep.input.user_position = eye.global_position
	sheep.input.user_distance = eye.global_position.length()
	cast.reply.speaking = true
	sheep.reply.speaking = true
	mini.reply.speaking = true
	for i in 120:
		cast.set_attention(cast.to_local(eye.global_position))
		mini.set_attention(mini.to_local(eye.global_position), mini.global_position.distance_to(eye.global_position))
		cast._process(0.01)
		sheep.advance(0.01)
		mini._process(0.01)
	check(absf(cast.reply.yaw) > 0.35 and absf(sheep.reply.yaw) > 0.35 and absf(mini.reply.yaw) > 0.35,
		"front-side listener swivels every pet past 0.35 rad")
	cast.reply.speaking = false
	sheep.reply.speaking = false
	mini.reply.speaking = false
	for i in 180:
		cast.set_attention(cast.to_local(eye.global_position))
		mini.set_attention(mini.to_local(eye.global_position), mini.global_position.distance_to(eye.global_position))
		cast._process(0.01)
		sheep.advance(0.01)
		mini._process(0.01)
		if cast.reply.engaged:
			check(cast.reply.focus.distance_to(cast.to_local(eye.global_position)) < 0.01,
				"cast front-side focus stays on listener during swivel-back (tick %d)" % i)
		if sheep.reply.engaged:
			check(sheep.reply.focus.distance_to(sheep.to_local(eye.global_position)) < 0.01,
				"sheep front-side focus stays on listener during swivel-back (tick %d)" % i)
		if mini.reply.engaged:
			check(mini.reply.focus.distance_to(mini.to_local(eye.global_position)) < 0.01,
				"miniature front-side focus stays on listener during swivel-back (tick %d)" % i)
		check(cast_head.rotation.x < -0.14 and mini_head.rotation.x < -0.20 and sheep.gaze.eyes.position.y > 1.35,
			"front-side settle never dips toward forward default (tick %d)" % i)
	check(not cast.reply.engaged and not sheep.reply.engaged and not mini.reply.engaged,
		"front-side listener cleanly disengages after swivel-back")
	mini.free()
	sheep.free()
	cast.free()
	eye.free()
