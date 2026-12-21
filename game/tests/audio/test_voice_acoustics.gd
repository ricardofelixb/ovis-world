extends "res://tests/case.gd"

const SessionState = preload("res://core/session.gd")
const Speaker = preload("res://core/voice/speaker.gd")
const Preview = preload("res://core/settings/voice_preview.gd")


func test_only_roaming_speech_tracks_listener_direction_and_distance() -> void:
	var reply := AudioServer.get_bus_index(&"Reply")
	var voice := AudioServer.get_bus_index(&"Voice")
	check(AudioServer.get_bus_send(reply) == &"Voice" and AudioServer.get_bus_send(voice) == &"Master",
		"room effects precede the speech fader")
	check(AudioServer.get_bus_effect_count(reply) == 2, "Reply needs a filter and short reverb")
	if failures:
		return
	var filter := AudioServer.get_bus_effect(reply, 0) as AudioEffectLowPassFilter
	var room := AudioServer.get_bus_effect(reply, 1) as AudioEffectReverb
	var tree := Engine.get_main_loop() as SceneTree
	var eye := Camera3D.new()
	tree.root.add_child(eye)
	var actor := Node3D.new()
	tree.root.add_child(actor)
	var speaker := Speaker.new()
	actor.add_child(speaker)
	speaker.mount()
	speaker.roaming_source = weakref(actor)
	speaker.sentence({"sentence_id":1, "text":"Test.", "final":false})
	actor.position.z = -1
	speaker._process(1.0)
	check(speaker.bus == &"Reply" and filter.cutoff_hz == 20500 and room.dry == 1.0
		and is_equal_approx(room.wet, 0.04), "close frontal voice stays clear")
	eye.rotate_y(PI)
	speaker._process(0.016)
	check(filter.cutoff_hz > 4500 and filter.cutoff_hz < 20500, "head turn eases in")
	speaker._process(1.0)
	check(filter.cutoff_hz >= 3800 and filter.cutoff_hz <= 4500, "rear speech loses highs")
	eye.rotate_y(PI)
	actor.position.z = -12
	speaker._process(0.016)
	check(room.wet > 0.04 and room.wet < 0.19, "reflections ease in")
	speaker._process(1.0)
	check(absf(filter.cutoff_hz - 5500) < 1 and absf(room.wet - 0.20) < 0.001,
		"distant frontal speech loses highs and gains reflections")
	var preview := Preview.new()
	eye.add_child(preview)
	var session := tree.root.get_node("Session") as SessionState
	preview.setup(session.link)
	check(preview.bus == &"Voice" and AudioServer.get_bus_effect_count(voice) == 0,
		"centered preview bypasses all room processing")
	speaker.interrupt()
	check(filter.cutoff_hz == 20500 and is_equal_approx(room.wet, 0.04), "interrupt during preroll resets Reply")
	speaker.sentence({"sentence_id":2, "text":"Test.", "final":true})
	speaker._process(1.0)
	check(room.wet > 0.19, "next reply picks up the room")
	speaker._process(3.0)
	check(filter.cutoff_hz == 20500 and is_equal_approx(room.wet, 0.04), "natural release resets Reply")
	actor.free()
	eye.free()
