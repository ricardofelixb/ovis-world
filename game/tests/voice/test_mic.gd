extends "res://tests/case.gd"

const Mic = preload("res://core/voice/mic.gd")


func test_only_lit_frames_become_mono_pcm_and_early_release_drops() -> void:
	var mic := Mic.new()
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.add_child(mic)
	var glyph := Control.new()
	mic.add_child(glyph)
	mic.setup(glyph, AudioStreamGenerator.new())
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
	for i in 21:
		mic.feed(frames, 16000)
	check(mic.finish().size() == 44 + 60 * 32000, "hard 60 second limit")
	mic.free()
