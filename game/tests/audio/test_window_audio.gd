extends "res://tests/case.gd"

const AudioDirector = preload("res://core/audio/audio_director.gd")
const Ambience = preload("res://worlds/meridian/ambience.gd")
var room := preload("res://worlds/meridian/meridian.tscn").instantiate() as Node3D
var sound := AudioDirector.new()
var weather := AudioDirector.Weather.new(41)
var clock := AudioDirector.TimeOfDay.new()


func _start() -> void:
	(Engine.get_main_loop() as SceneTree).root.add_child(room)
	room.add_child(sound)
	clock.set_override(0)
	sound.mount(room, weather, clock)


func test_window_beds_span_the_glass_and_share_the_weather_mix() -> void:
	_start()
	var voices := sound.find_children("*", "AudioStreamPlayer3D", true, false)
	for stem: String in ["rain_glass", "distant_city"]:
		var primary := sound.get_node(stem) as AudioStreamPlayer3D
		var left := primary.position.x
		var right := left
		var bed: Array[AudioStreamPlayer3D] = []
		var pitches := []
		var offsets := []
		for voice: AudioStreamPlayer3D in voices:
			if voice.stream != primary.stream:
				continue
			bed.append(voice)
			check(voice == primary or voice.get_parent() != sound, "keep spread out of desk cue discovery")
			check(voice.bus == &"Glass" and voice.global_position.z == -7, stem + " on the north glass")
			left = minf(left, voice.global_position.x)
			right = maxf(right, voice.global_position.x)
			check(voice.pitch_scale not in pitches and absf(voice.pitch_scale - 1) < 0.01, stem + " subtle detuning")
			pitches.append(voice.pitch_scale)
			check(voice.playing == AudioDirector.has_output(), stem + " respects silent output")
			if voice.playing:
				check(voice.get_playback_position() not in offsets, stem + " staggered loop starts")
				offsets.append(voice.get_playback_position())
		check(left <= -22 and right >= 10 and pitches.size() >= 3, stem + " covers both wings")

		weather.set_state(&"rain", 10)
		for step in 3:
			clock.set_override(step * 6.25)
			sound._process(0)
			var gain := weather.rain * 0.82 if stem == "rain_glass" else db_to_linear(lerpf(-9, -2, clock.daylight))
			for voice in bed:
				check(is_equal_approx(voice.volume_linear, gain / sqrt(bed.size())), stem + " shares the original power")
			weather.advance(5)
	room.free()


func test_train_crosses_the_listener_in_both_directions_without_moving_thunder() -> void:
	_start()
	var eye := Camera3D.new()
	room.add_child(eye)
	eye.position = Vector3(-6, 1.6, 0)
	eye.make_current()
	var train := sound.get_node("passing_train") as AudioStreamPlayer3D
	var rest := train.position
	var thunder := (sound.get_node("Ambience") as Ambience)._thunder
	var rumble := thunder.position
	thunder.play()
	for direction: int in [1, -1]:
		# Queue known playback positions without waiting on the Dummy mixer.
		for fraction: float in [0.0, 0.25, 0.5, 0.75, 0.99]:
			train.play(train.stream.get_length() * fraction)
			sound._process(0)
			var expected := -6 + direction * (fraction - 0.5) * 48
			check(train.position.z < -7 and is_equal_approx(train.position.x, expected), "follow the clip outside the glass")
			check(absf(train.pitch_scale - 1) < 0.03, "subtle Doppler shift")
			if fraction < 0.5:
				check(train.pitch_scale > 1, "higher pitch approaching")
			elif fraction > 0.5:
				check(train.pitch_scale < 1, "lower pitch receding")
			else:
				check(is_equal_approx(train.pitch_scale, 1), "neutral pitch at closest approach")
				eye.position.x += direction * 10
				sound._process(0)
				check(train.pitch_scale > 1, "still approaching a listener farther along the glass")
				eye.position.x = -6
			check(thunder.playing and thunder.position == rumble and is_equal_approx(thunder.pitch_scale, 0.45),
				"a passing train must not move, stop or retune thunder")
		train.stop()
		sound._process(0)
		check(train.position == rest and train.pitch_scale == 1, "reset between passes")
	thunder.stop()
	room.free()
