extends "res://tests/case.gd"

const RoomTyping = preload("res://core/audio/room_typing.gd")
const AudioDirector = preload("res://core/audio/audio_director.gd")
const Occlusion = preload("res://core/audio/occlusion.gd")
const Floor = preload("res://worlds/meridian/floor.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const SessionState = preload("res://core/session.gd")
const Peer = preload("res://tests/interaction/speech-interrupt.gd").Peer


func test_asmr_bank_is_warm_thocky_varied_and_non_clipping() -> void:
	var typing := RoomTyping.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(typing)
	var alphas := typing.clips(&"alpha")
	var spaces := typing.clips(&"space")
	var enters := typing.clips(&"enter")
	check(alphas.size() >= 6, "at least 6 alpha variants for natural variety")
	check(spaces.size() >= 2 and enters.size() >= 2, "distinct spacebar and return variants")
	for kind: StringName in [&"alpha", &"space", &"enter"]:
		for clip: AudioStreamWAV in typing.clips(kind):
			check(not clip.stereo and clip.mix_rate == RoomTyping.RATE, "%s clip is 48kHz mono" % kind)
			var samples := _decode_s16(clip.data)
			check(samples.size() > 1600, "%s clip has full stroke and damped release" % kind)
			var peak := 0.0
			for s in samples:
				peak = maxf(peak, absf(s))
			check(peak > 0.15 and peak <= 0.96, "%s clip has clean non-clipping peak (%.2f)" % [kind, peak])
			check(absf(samples[0]) < 0.02 and absf(samples[-1]) < 0.02, "%s clip endpoints are clean" % kind)
			# ASMR thock sits in warm low/mid frequencies, not harsh high-frequency clicks.
			var high_diff := _hf_ratio(samples)
			check(high_diff < 0.28, "%s clip stays warm and muted without harsh treble (hf=%.3f)" % [kind, high_diff])
	typing.free()


func test_spatial_routing_proximity_cap_focus_skip_and_silence_edges() -> void:
	var session := SessionState.new()
	var room := preload("res://worlds/meridian/meridian.tscn").instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(room)
	room.add_child(session)
	var binder := Binder.new()
	room.add_child(binder)
	binder.mount(session, room, "")
	var sound := AudioDirector.new()
	room.add_child(sound)
	sound.mount(room, AudioDirector.Weather.new(41), AudioDirector.TimeOfDay.new())
	var updates := preload("res://core/interaction/lead_updates.gd").new()
	room.add_child(updates)
	updates.setup(session)
	var board := binder.board
	var cues_emitted: Array[String] = []
	sound.bind_events(session, board, func(_t: String) -> void: pass, updates)
	sound.bind_room_typing(binder)
	sound.cue_played.connect(func(stem: String, _t: String) -> void: cues_emitted.append(stem))
	var typing := sound.get_node_or_null("RoomTyping") as RoomTyping
	check(typing != null, "RoomTyping mounts under AudioDirector")
	# Must not pollute AudioDirector's direct AudioStreamPlayer3D children.
	for voice: AudioStreamPlayer3D in typing.voices():
		check(voice.bus == &"Ambience", "ambient typing routes to Ambience for automatic Voice/seat ducking")
		check(voice.area_mask == AudioDirector.SOUND_LAYER, "ambient typing uses room reverb zones")
		check(voice.attenuation_filter_cutoff_hz <= 3200.0, "ambient typing muffles gently with distance")
	var eye := Camera3D.new()
	room.add_child(eye)
	eye.make_current()
	var agents := {}
	for i in 6:
		agents["w%d" % i] = {"key": "w%d" % i, "attention": "working", "species": "bot", "freshness": "live"}
	session.link.state = SessionState.Link.State.READY
	session.link.receive({"v": 1, "type": "link.state", "state": "connected"})
	session.mirror.apply({"type": "world.snapshot", "rev": 1, "agents": agents, "machines": {}})
	# Stand near desk 0 and force typing bursts on all 6 working desks.
	var near_desk := binder.stations[0].desk
	eye.global_position = near_desk.global_position + Vector3(0, 1.5, 1.8)
	for i in 6:
		binder.stations[i].cues._burst = 0.65
		binder.stations[i].cues._remaining = 10.0
	var heard_keys: Dictionary[String, int] = {}
	var kinds: Dictionary[StringName, int] = {}
	var pitches: Dictionary[int, bool] = {}
	var last_clip: AudioStreamWAV = null
	var alpha_repeats := 0
	var last_kind := &""
	var min_gap := INF
	var last_stroke_t := -INF
	var now := 0.0
	for _tick in 220:
		var prev_count := typing.stroke_count
		typing.advance(0.05)
		now += 0.05
		if typing.stroke_count > prev_count:
			heard_keys[typing.last_agent_key] = heard_keys.get(typing.last_agent_key, 0) + 1
			kinds[typing.last_kind] = kinds.get(typing.last_kind, 0) + 1
			pitches[roundi(typing.last_pitch * 1000.0)] = true
			if typing.last_kind == &"alpha" and last_kind == &"alpha" and typing.last_stream == last_clip:
				alpha_repeats += 1
			last_clip = typing.last_stream
			last_kind = typing.last_kind
			if last_stroke_t > -1.0:
				min_gap = minf(min_gap, now - last_stroke_t)
			last_stroke_t = now
	check(typing.stroke_count >= 12, "ambient typing plays during working bursts (%d)" % typing.stroke_count)
	check(typing.last_volume_db >= -20.0 and typing.last_volume_db <= -4.0, "nearby typing sits audibly above the room bed (%.1f dB)" % typing.last_volume_db)
	check(heard_keys.size() <= RoomTyping.MAX_AUDIBLE_DESKS, "caps audible desks at once (%d)" % heard_keys.size())
	check(heard_keys.has(binder.stations[0].key), "closest working desk is prioritized")
	var alpha_count: int = kinds.get(&"alpha", 0)
	var space_count: int = kinds.get(&"space", 0)
	check(alpha_count > 0 and space_count > 0, "produces natural mix of alpha and spacebar (%s)" % [kinds])
	check(pitches.size() > 4, "varies keystroke pitch naturally")
	check(alpha_repeats == 0, "never repeats the exact same alpha sample back to back")
	check(min_gap >= RoomTyping.MIN_ROOM_GAP - 0.001, "enforces global room gap against clatter (%.3fs)" % min_gap)
	check(cues_emitted.is_empty(), "ambient typing never emits cue_played")
	# Focused desk is skipped so live terminal output never doubles up.
	var focused_key := binder.stations[0].key
	session.focused_agent_key = focused_key
	var before_focus := typing.stroke_count
	var focused_played := false
	for _tick in 80:
		var prev := typing.stroke_count
		typing.advance(0.05)
		if typing.stroke_count > prev and typing.last_agent_key == focused_key:
			focused_played = true
	check(not focused_played, "focused desk is skipped by ambient typing")
	check(typing.stroke_count >= before_focus, "non-focused nearby desk still stays alive")
	# Far away camera silences all desks.
	session.focused_agent_key = ""
	eye.global_position = Vector3(0, 1.5, 45)
	var before_far := typing.stroke_count
	for _tick in 40:
		typing.advance(0.05)
	check(typing.stroke_count == before_far, "desks beyond max_distance stay silent")
	# Reduced motion silences ambient typing.
	eye.global_position = near_desk.global_position + Vector3(0, 1.5, 1.8)
	session.reduced_motion = true
	session.mirror.apply({"type": "world.snapshot", "rev": 2, "agents": agents, "machines": {}})
	var before_reduced := typing.stroke_count
	for _tick in 40:
		typing.advance(0.05)
	check(typing.stroke_count == before_reduced, "reduced motion silences ambient typing")
	room.free()


func test_typing_behind_the_library_wall_and_reuse_in_the_open() -> void:
	Occlusion.configure(Floor.new())
	var session := SessionState.new()
	var room := preload("res://worlds/meridian/meridian.tscn").instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(room)
	room.add_child(session)
	var binder := Binder.new()
	room.add_child(binder)
	binder.mount(session, room, "")
	var typing := RoomTyping.new()
	room.add_child(typing)
	typing.bind(session, binder)
	var eye := Camera3D.new()
	room.add_child(eye)
	eye.make_current()
	session.link.state = SessionState.Link.State.READY
	session.link.receive({"v":1, "type":"link.state", "state":"connected"})
	session.mirror.apply({"type":"world.snapshot", "rev":1, "machines":{}, "agents":{
		"a":{"key":"a", "attention":"working", "species":"bot", "freshness":"live"}}})
	var station := binder.stations[0]
	station.cues._burst = 0.65
	station.desk.global_position = Vector3(-21, 0, 0)
	eye.global_position = Vector3(-16, 1.5, 0)
	var quietest_clear := RoomTyping.BASE_DB - 3.5 # Typist bias, accent and stroke variation.
	for voice in typing.voices():
		typing.advance(1.0)
		check(voice.attenuation_filter_cutoff_hz <= 1100 and voice.volume_db < quietest_clear,
			"the wall softens and attenuates each stroke")
	eye.global_position.x = -24
	for voice in typing.voices():
		typing.advance(1.0)
		check(voice.attenuation_filter_cutoff_hz == 2800 and voice.volume_db >= quietest_clear,
			"reused players lose the wall filter and trim")
	# Force the same return-key roll on two burst endings. Only the one
	# that leaves the agent working should make a sound.
	var typist := typing._typist_for(station.key)
	for status: String in ["working", "idle"]:
		station.cues._burst = 0.65
		typing.advance(1.0)
		var before := typing.stroke_count
		station.cues.apply({"key": station.key, "attention": status, "species": "bot"}, false, false)
		station.cues._burst = 0.0
		typist.rng.seed = 0
		typing.advance(1.0)
		if status == "working":
			check(typing.stroke_count == before + 1 and typing.last_kind == &"enter", "working pause plays return")
		else:
			check(typing.stroke_count == before, "idle mug steam never triggers a return key")
	room.free()
	Occlusion.clear()


func test_floor_change_stops_playing_voices_and_resets_typists() -> void:
	var session := SessionState.new()
	# The occupied room's pull request board sends a watch.
	var peer := Peer.new()
	peer.mirror = session.mirror
	session.link = peer
	var room := preload("res://worlds/meridian/meridian.tscn").instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(room)
	room.add_child(session)
	var binder := Binder.new()
	room.add_child(binder)
	binder.mount(session, room, "")
	var sound := AudioDirector.new()
	room.add_child(sound)
	sound.mount(room, AudioDirector.Weather.new(41), AudioDirector.TimeOfDay.new())
	var updates := preload("res://core/interaction/lead_updates.gd").new()
	room.add_child(updates)
	updates.setup(session)
	sound.bind_events(session, binder.board, func(_t: String) -> void: pass, updates)
	sound.bind_room_typing(binder)
	var typing := sound.get_node("RoomTyping") as RoomTyping
	var eye := Camera3D.new()
	room.add_child(eye)
	eye.make_current()
	# Two machines -> Floor 1 has working agent, Floor 2 is vacant.
	session.link.state = SessionState.Link.State.READY
	session.link.receive({"v": 1, "type": "link.state", "state": "connected"})
	session.mirror.apply({"type": "world.snapshot", "rev": 1,
		"machines": {"m1": {"id": "m1", "name": "One", "state": "connected", "freshness": "live"},
			"m2": {"id": "m2", "name": "Two", "state": "connected", "freshness": "live"}},
		"agents": {"a1": {"key": "a1", "machineId": "m1", "workspaceId": "ws1",
			"attention": "working", "species": "bot", "freshness": "live"}}})
	eye.global_position = binder.stations[0].desk.global_position + Vector3(0, 1.5, 1.8)
	binder.stations[0].cues._burst = 0.7
	binder.stations[0].cues._remaining = 10.0
	for _tick in 25:
		typing.advance(0.05)
		if typing.stroke_count > 0:
			break
	check(typing.stroke_count > 0, "floor 1 starts typing")
	# Force an active voice playback even in headless mode to verify stop() on travel.
	var v0 := typing.voices()[0]
	v0.stream = typing.clips(&"alpha")[0]
	v0.play()
	var resets_before := typing.reset_count
	binder.travel(2)
	check(typing.reset_count == resets_before + 1, "floor change resets room typing immediately")
	check(not v0.playing, "floor change stops previous floor voice")
	var strokes_after := typing.stroke_count
	for _tick in 20:
		typing.advance(0.05)
	check(typing.stroke_count == strokes_after, "vacant destination floor stays silent")
	room.free()


static func _decode_s16(data: PackedByteArray) -> PackedFloat32Array:
	var n := data.size() >> 1
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		out[i] = float(data.decode_s16(i * 2)) / 32768.0
	return out


static func _hf_ratio(samples: PackedFloat32Array) -> float:
	# First-difference RMS / total RMS approximates high-frequency harshness.
	var total := 0.0
	var diff := 0.0
	for i in range(1, samples.size()):
		total += samples[i] * samples[i]
		var d := samples[i] - samples[i - 1]
		diff += d * d
	return sqrt(diff / maxf(total, 0.000001))
