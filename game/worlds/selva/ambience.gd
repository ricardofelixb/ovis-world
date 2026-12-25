extends Node

const Contract = preload("res://core/world_contract.gd")
const AudioDirector = preload("res://core/audio/audio_director.gd")
const Weather = preload("res://worlds/shared/weather.gd")
const TimeOfDay = preload("res://worlds/shared/time_of_day.gd")

const RIVER_SPAN := 38.0

var _director: AudioDirector
var _weather: Weather
var _clock: TimeOfDay
var _waterfall: AudioStreamPlayer3D
var _river: Array[AudioStreamPlayer3D] = []
var _jungle_day: Array[AudioStreamPlayer3D] = []
var _jungle_night: Array[AudioStreamPlayer3D] = []
var _rain: Array[AudioStreamPlayer3D] = []
var _thunder: AudioStreamPlayer3D


func mount(director: AudioDirector, room: Node3D, weather: Weather, clock: TimeOfDay) -> void:
	name = "Ambience"
	_director = director
	_weather = weather
	_clock = clock

	var rack := Contract.find_anchor(room, "rack").global_position + Vector3.UP
	director.add_source("server_fans", &"Ambience", rack, -14, true).area_mask = AudioDirector.SOUND_LAYER

	# Distant twin waterfall pouring into the emerald plunge pool north of the pavilion.
	_waterfall = director.add_source("selva_waterfall", &"Glass", Vector3(0.4, 2.0, -25.0), -8, true)
	_waterfall.unit_size = 18.0

	var spread := Node3D.new()
	spread.name = "JungleSpread"
	director.add_child(spread)

	# Wide emerald river murmur flowing across the north gorge & around the east flank.
	_river = director.add_window_bed(spread, "selva_river", Vector3(0.0, -1.5, -14.0), RIVER_SPAN)
	# Diurnal tropical canopy beds crossfaded by clock.daylight.
	_jungle_day = director.add_window_bed(spread, "selva_jungle_day", Vector3(-6.0, 4.0, -12.0), RIVER_SPAN)
	_jungle_night = director.add_window_bed(spread, "selva_jungle_night", Vector3(-6.0, 4.0, 11.0), RIVER_SPAN)
	# Warm tropical rain drumming across the overhanging timber shake roof.
	_rain = director.add_window_bed(spread, "selva_rain_roof", Vector3(-6.0, 5.4, 0.0), RIVER_SPAN)

	# Distant thunder rolling over the gorge; respects reduce_flashes.
	_thunder = director.add_source("passing_train", &"Glass", Vector3(2.0, 9.0, -22.0), -20)
	_thunder.pitch_scale = 0.42
	weather.lightning.connect(_rumble)
	advance(0.0)


func _rumble() -> void:
	if not _weather.reduce_flashes and AudioDirector.has_output():
		_thunder.play()


func advance(_delta: float) -> void:
	var day := _clock.daylight
	var rain := _weather.rain
	var canopy_duck := lerpf(1.0, 0.45, rain)
	if _waterfall:
		_waterfall.volume_linear = db_to_linear(lerpf(-9.0, -5.5, rain))
	_director.set_bed_gain(_river, db_to_linear(lerpf(-10.0, -7.0, rain)))
	_director.set_bed_gain(_jungle_day, db_to_linear(-6.0) * day * canopy_duck)
	_director.set_bed_gain(_jungle_night, db_to_linear(-6.0) * (1.0 - day) * canopy_duck)
	_director.set_bed_gain(_rain, rain * 0.88)
	if _weather.reduce_flashes and _thunder.playing:
		_thunder.stop()


func _exit_tree() -> void:
	if _weather and _weather.lightning.is_connected(_rumble):
		_weather.lightning.disconnect(_rumble)
