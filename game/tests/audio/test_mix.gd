extends "res://tests/case.gd"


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
