extends Node

const Contract = preload("res://core/world_contract.gd")
const AudioDirector = preload("res://core/audio/audio_director.gd")
const Weather = preload("res://worlds/shared/weather.gd")
const TimeOfDay = preload("res://worlds/shared/time_of_day.gd")
const PANORAMA := preload("window_reflection.gd").ROOM

var _director: AudioDirector
var _weather: Weather
var _clock: TimeOfDay
var _rain: Array[AudioStreamPlayer3D] = []
var _city: Array[AudioStreamPlayer3D] = []
var _hvac: AudioStreamPlayer3D
var _train: AudioStreamPlayer3D
var _thunder: AudioStreamPlayer3D
var _train_in := randf_range(540, 840)
var _train_direction := 1.0
var _train_passing := false


func mount(director: AudioDirector, room: Node3D, weather: Weather, clock: TimeOfDay) -> void:
	name = "Ambience"
	_director = director
	_weather = weather
	_clock = clock
	_hvac = director.add_source("room_hvac", &"Ambience", Vector3(2, 3, 0), -1, true)
	var rack := Contract.find_anchor(room, "rack").global_position + Vector3.UP
	director.add_source("server_fans", &"Ambience", rack, -9, true).area_mask = AudioDirector.SOUND_LAYER
	var spread := Node3D.new()
	spread.name = "WindowSpread"
	director.add_child(spread)
	_city = director.add_window_bed(spread, "distant_city", Vector3(-2, 1, PANORAMA.position.z), PANORAMA.size.x)
	_rain = director.add_window_bed(spread, "rain_glass", Vector3(5, 2, PANORAMA.position.z), PANORAMA.size.x)
	var beacon := director.add_source("room_hvac", &"Glass", Vector3(-6, 6, -8), -17, true)
	beacon.pitch_scale = 1.7
	var track := Vector3(PANORAMA.get_center().x, 0, PANORAMA.position.z - 1)
	_train = director.add_source("passing_train", &"Glass", track, -10)
	# Use only the low rumble of the pass, stretched and well below the rain.
	_thunder = director.add_source("passing_train", &"Glass", Vector3(4, 6, -9), -21)
	_thunder.pitch_scale = 0.45
	weather.lightning.connect(_rumble)
	advance(0)


func _rumble() -> void:
	if not _weather.reduce_flashes and AudioDirector.has_output():
		_thunder.play()


func advance(delta: float) -> void:
	# Start just beyond the indoor walk limit, where only the door is reachable.
	# Keep the same loops, spatial spread and Glass bus on both sides.
	var eye := _director.get_viewport().get_camera_3d()
	var outside := 0.0
	if eye:
		var p := eye.global_position
		if preload("floor.gd").BALCONY.grow(0.5).has_point(Vector2(p.x, p.z)):
			outside = smoothstep(6.5, 8.5, -p.z)
	_director.set_bed_gain(_rain, _weather.rain * lerpf(0.82, 0.98, outside))
	_director.set_bed_gain(_city, db_to_linear(lerpf(-9, -2, _clock.daylight) + 3.5 * outside))
	_train.volume_db = -10 + 3 * outside
	_hvac.volume_db = -1 - 5 * outside
	if _weather.reduce_flashes and _thunder.playing:
		_thunder.stop()
	_train_in -= delta
	if _train_in <= 0:
		if AudioDirector.has_output():
			_train.play()
		_train_in = randf_range(540, 840)
	if _train.playing:
		_move_train()
	elif _train_passing:
		_train_passing = false
		_train_direction *= -1
		_train.position.x = PANORAMA.get_center().x
		_train.pitch_scale = 1.0


func _move_train() -> void:
	_train_passing = true
	# Follow the clip, not the scheduling delta or a timer that can drift with pitch.
	var duration := _train.stream.get_length()
	var progress := clampf(_train.get_playback_position() / duration, 0, 1)
	var travel := _train_direction * PANORAMA.size.x
	_train.position.x = PANORAMA.get_center().x + travel * (progress - 0.5)
	# Only the component of the train's velocity toward the listener shifts pitch.
	var eye := _director.get_viewport().get_camera_3d()
	var listener := _director.to_local(eye.get_camera_transform().origin) if eye else PANORAMA.get_center()
	var closing_speed := travel / duration * _train.position.direction_to(listener).x
	_train.pitch_scale = 1.0 + closing_speed / 343.0


func _exit_tree() -> void:
	if _weather and _weather.lightning.is_connected(_rumble):
		_weather.lightning.disconnect(_rumble)
