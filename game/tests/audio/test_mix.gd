extends "res://tests/case.gd"


func test_rain_follows_the_same_crossfade_as_the_glass() -> void:
	var room := preload("res://worlds/testbench/testbench.tscn").instantiate() as Node3D
	var sound := preload("res://core/audio/audio_director.gd").new()
	var weather := preload("res://worlds/meridian/weather.gd").new(41)
	var clock := preload("res://worlds/meridian/time_of_day.gd").new()
	(Engine.get_main_loop() as SceneTree).root.add_child(room)
	room.add_child(sound)
	sound.call("mount", room, weather, clock)
	var rain := sound.get_node_or_null("rain_glass") as AudioStreamPlayer3D
	check(rain != null, "rain layer missing")
	if rain:
		check(rain.bus == &"Glass" and rain.volume_linear < 0.001, "dry glass")
		weather.set_state(&"rain", 10)
		weather.advance(5)
		sound.call("_process", 5)
		var halfway := rain.volume_linear
		weather.advance(5)
		sound.call("_process", 5)
		check(halfway > 0 and halfway < rain.volume_linear, "rain should fade in")
		check((rain.stream as AudioStreamOggVorbis).loop, "rain must not stop after 32 seconds")
	room.free()


func test_voice_controls_the_ambience_return_including_glass() -> void:
	for bus: String in ["Master", "Ambience", "Glass", "Foley", "Cues", "Voice"]:
		check(AudioServer.get_bus_index(bus) >= 0, "missing " + bus)
	if failures:
		return
	var glass := AudioServer.get_bus_index("Glass")
	check(AudioServer.get_bus_send(glass) == &"Ambience", "exterior bypasses ambience")
	check(AudioServer.get_bus_effect(glass, 0) is AudioEffectLowPassFilter, "missing occlusion")
	var ambience := AudioServer.get_bus_index("Ambience")
	var duck := AudioServer.get_bus_effect(ambience, 0) as AudioEffectCompressor
	check(duck != null and duck.sidechain == &"Voice", "speech must duck the room")
