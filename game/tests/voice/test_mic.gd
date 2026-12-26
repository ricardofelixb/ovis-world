extends "res://tests/case.gd"

const Mic = preload("res://core/voice/mic.gd")


func test_only_lit_frames_become_mono_pcm_and_early_release_drops() -> void:
	var mic := Mic.new()
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.add_child(mic)
	var glyph := Control.new()
	mic.add_child(glyph)
	mic.setup(glyph, null)
	var frames := PackedVector2Array()
	frames.resize(48000)
	frames.fill(Vector2(1, 0))
	mic.feed(frames, 48000)
	check(not glyph.visible and mic.samples == 0, "no input while dark")
	mic.start()
	check(glyph.visible and mic.recording, "lit before input")
	mic.feed(frames, 48000)
	var clip := mic.finish()
	check(not glyph.visible and not mic.recording, "stop extinguishes mic")
	check(clip.size() == 32044 and clip.decode_u32(24) == 16000 and clip.decode_s16(44) == 16384, "mono WAV")
	mic.start()
	mic.feed(frames.slice(0, 10), 48000)
	check(mic.finish().is_empty(), "accidental tap")
	mic.start()
	glyph.hide()
	mic.feed(frames, 48000)
	check(not mic.recording and mic.samples == 0, "hiding indicator stops capture")
	mic.start()
	for i in 101:
		mic.feed(frames, 16000)
	check(mic.finish().size() == 44 + 300 * 32000, "hard 300 second limit")
	mic.free()


func test_countdown_emits_only_in_final_30_seconds_without_extra_ticks() -> void:
	var mic := Mic.new()
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.add_child(mic)
	var glyph := Control.new()
	mic.add_child(glyph)
	mic.setup(glyph, null)
	var counts: Array[int] = [0, 0] # [ticks, limited]
	var countdowns: Array[int] = []
	mic.tick.connect(func() -> void: counts[0] += 1)
	mic.countdown_changed.connect(func(left: int) -> void: countdowns.append(left))
	mic.limit_reached.connect(func() -> void: counts[1] += 1)

	mic.start()
	check(counts[0] == 1 and countdowns.is_empty(), "start emits tick once and stays silent above 30s left")

	# Feed 269 seconds of audio -> 31 seconds left, still outside the warning window.
	var one_sec := PackedVector2Array()
	one_sec.resize(Mic.RATE)
	for i in 269:
		mic.feed(one_sec, Mic.RATE)
	check(countdowns.is_empty() and mic.countdown_seconds() == 0, "no countdown at 31s left")

	# Feed 1 more second -> 30 seconds left enters countdown without firing tick.
	mic.feed(one_sec, Mic.RATE)
	check(countdowns == [30] and mic.countdown_seconds() == 30 and counts[0] == 1, "countdown starts at 30s without tick click")

	# Wall deadline can also drive the countdown ahead of sample count.
	mic._deadline = Time.get_ticks_msec() + 12300
	mic._process(0.016)
	check(countdowns == [30, 13] and mic.countdown_seconds() == 13 and counts[0] == 1, "wall deadline updates countdown without tick")

	# Expiring fires limit_reached once and finishes cleanly.
	mic._deadline = Time.get_ticks_msec() - 1
	mic._process(0.016)
	check(counts[1] == 1 and not mic.recording and mic.countdown_seconds() == 0 and counts[0] == 2, "expiry stops mic and resets countdown")

	# Fresh recording starts clean without stale countdown state.
	countdowns.clear()
	mic.start()
	check(mic.countdown_seconds() == 0 and countdowns.is_empty(), "new take resets countdown")
	mic.finish(true)
	mic.free()
