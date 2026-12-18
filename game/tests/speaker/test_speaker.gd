extends "res://tests/case.gd"

const Speaker = preload("res://core/voice/speaker.gd")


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
