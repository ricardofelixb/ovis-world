extends "res://tests/case.gd"

const SessionState = preload("res://core/session.gd")
const Speaker = preload("res://core/voice/speaker.gd")
const Occlusion = preload("res://core/audio/occlusion.gd")
const Floor = preload("res://worlds/meridian/floor.gd")
const Preview = preload("res://core/settings/voice_preview.gd")

var tree := Engine.get_main_loop() as SceneTree
var eye := Camera3D.new()
var actor := Node3D.new()
var speaker := Speaker.new()
var reply := AudioServer.get_bus_index(&"Reply")
var filter: AudioEffectLowPassFilter
var room: AudioEffectReverb


func _start() -> void:
	Occlusion.configure(Floor.new())
	tree.root.add_child(eye)
	tree.root.add_child(actor)
	actor.add_child(speaker)
	speaker.mount()
	speaker.roaming_source = weakref(actor)
	speaker.sentence({"sentence_id":1, "text":"Test.", "final":false})
	filter = AudioServer.get_bus_effect(reply, 0) as AudioEffectLowPassFilter
	room = AudioServer.get_bus_effect(reply, 1) as AudioEffectReverb


func test_reply_uses_the_strongest_partition_on_the_segment() -> void:
	_start()
	eye.position = Vector3(-2.5, 1, 0)
	actor.position = Vector3(-4, 1, 0)
	speaker._process(0.016)
	check(filter.cutoff_hz == 3200 and speaker.volume_db == -2.5, "first syllable starts behind studio glass")
	actor.position.x = -15
	speaker._process(1.0)
	check(absf(filter.cutoff_hz - 3200) < 1 and is_equal_approx(speaker.volume_db, -8.5),
		"two panes cost one glass cut plus distance")
	actor.position.x = -21
	speaker._process(1.0)
	check(absf(filter.cutoff_hz - 1100) < 1 and is_equal_approx(speaker.volume_db, -12.0),
		"library wall wins over both panes without stacking losses")
	eye.position = Vector3(-17.75, 1, 3.5)
	actor.position = Vector3(-19.25, 1, 3.5)
	speaker._process(1.0)
	check(absf(filter.cutoff_hz - 20500) < 1 and absf(speaker.volume_db) < 0.01, "library doorway is open")
	eye.position.z = 5
	actor.position.z = 5
	speaker._process(1.0)
	check(absf(filter.cutoff_hz - 1100) < 1 and is_equal_approx(speaker.volume_db, -6.0), "solid jamb")
	actor.free()
	check(filter.cutoff_hz == 20500, "removing a speaking world clears occlusion")
	eye.free()
	Occlusion.clear()


func test_studio_entrance_panes_meet_the_returns_but_leave_the_door_open() -> void:
	_start()
	eye.position = Vector3(-12, 1.6, 4.5)
	actor.position = Vector3(-10.16, 0.743, 1.58)
	speaker._process(1.0)
	check(filter.cutoff_hz == 3200,
		"the west entrance corner filters desk 08 from the gallery")
	eye.position.x = -3
	actor.position.x = -4.84
	speaker._process(1.0)
	check(is_equal_approx(filter.cutoff_hz, 3200), "the east corner also meets its return")
	eye.position.x = -7.5
	actor.position.x = -7.5
	speaker._process(1.0)
	check(filter.cutoff_hz > 18000, "sound travels through the open studio doorway")
	actor.free()
	eye.free()
	Occlusion.clear()


func test_turning_away_preserves_consonants() -> void:
	_start()
	actor.position.z = -1
	speaker._process(1.0)
	check(speaker.bus == &"Reply" and filter.cutoff_hz == 20500 and room.dry == 1.0
		and is_equal_approx(room.wet, 0.03) and is_equal_approx(room.predelay_feedback, 0.0)
		and room.room_size <= 0.25, "close frontal voice stays clear")
	eye.rotate_y(PI)
	speaker._process(0.016)
	check(filter.cutoff_hz > 11000 and filter.cutoff_hz < 20500, "head turn eases in")
	speaker._process(1.0)
	check(filter.cutoff_hz >= 10500 and filter.cutoff_hz < 15000, "rear speech keeps detail")
	actor.free()
	eye.free()
	Occlusion.clear()


func test_distance_softens_only_roaming_speech() -> void:
	_start()
	var voice := AudioServer.get_bus_index(&"Voice")
	check(AudioServer.get_bus_send(reply) == &"Voice" and AudioServer.get_bus_send(voice) == &"Master",
		"room effects precede the speech fader")
	check(AudioServer.get_bus_effect_count(reply) == 4, "Reply needs a filter, short reverb, ear delay and head shadow")
	actor.position.z = -1
	speaker._process(1.0)
	actor.position.z = -12
	speaker._process(0.016)
	check(room.wet > 0.03 and room.wet < 0.095, "reflections ease in")
	speaker._process(1.0)
	check(absf(filter.cutoff_hz - 5500) < 1 and absf(room.wet - 0.10) < 0.001,
		"distant frontal speech loses highs and gains reflections")
	var preview := Preview.new()
	eye.add_child(preview)
	var session := tree.root.get_node("Session") as SessionState
	preview.setup(session.link)
	check(preview.bus == &"Voice" and AudioServer.get_bus_effect_count(voice) == 0,
		"centered preview bypasses all room processing")
	actor.free()
	eye.free()
	Occlusion.clear()


func test_preroll_interrupt_and_natural_release_reset_the_room() -> void:
	_start()
	actor.position.z = -12
	speaker._process(1.0)
	speaker.interrupt()
	check(filter.cutoff_hz == 20500 and is_equal_approx(room.wet, 0.03), "interrupt during preroll resets Reply")
	speaker.sentence({"sentence_id":2, "text":"Test.", "final":true})
	speaker._process(1.0)
	check(room.wet > 0.095, "next reply picks up the room")
	speaker._process(3.0)
	check(filter.cutoff_hz == 20500 and is_equal_approx(room.wet, 0.03), "natural release resets Reply")
	actor.free()
	eye.free()
	Occlusion.clear()


func test_moving_through_rooms_changes_voice_depth_and_reflections() -> void:
	_start()
	actor.position.z = -4
	speaker._process(1.0)
	check(speaker.volume_db < -2.5 and speaker.volume_db > -4.5, "first steps matter")
	eye.position = Vector3(-7, 1, 1)
	actor.position = eye.position + Vector3.FORWARD * 4
	speaker._process(1.0)
	var studio := Vector2(room.damping, room.room_size)
	eye.position.x = -23
	actor.position.x = -23
	speaker._process(1.0)
	check(room.damping > studio.x and room.room_size < studio.y, "library absorbs more than glass")
	eye.position = Vector3(-17, 1, 2.05)
	actor.position = Vector3(-20, 1, 2.05)
	speaker._process(1.0)
	check(filter.cutoff_hz > 1400 and filter.cutoff_hz < 15000, "some detail bends around the library doorway")
	actor.free()
	eye.free()
	Occlusion.clear()


func test_speaker_turn_gradually_softens_off_axis_speech() -> void:
	_start()
	actor.position.z = -1
	actor.rotation.y = PI / 2
	speaker._process(1.0)
	var side := speaker.emission_angle_filter_attenuation_db
	actor.rotation.y = PI
	speaker._process(1.0)
	check(side < 0.0 and side > -2.0 and speaker.emission_angle_filter_attenuation_db < side,
		"a sideways glance is clearer than facing away")
	actor.free()
	eye.free()
	Occlusion.clear()
