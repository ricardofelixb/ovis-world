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
var _jungle_day: AudioStreamPlayer3D
var _birds: AudioStreamPlayer3D
var _jungle_night: AudioStreamPlayer3D
var _wind: AudioStreamPlayer3D
var _rain: Array[AudioStreamPlayer3D] = []
var _thunder: AudioStreamPlayer3D


func mount(director: AudioDirector, room: Node3D, weather: Weather, clock: TimeOfDay) -> void:
	name = "Ambience"
	_director = director
	_weather = weather
	_clock = clock

	var rack := Contract.find_anchor(room, "rack").global_position + Vector3.UP
	director.add_source("server_fans", &"Ambience", rack, -19, true).area_mask = AudioDirector.SOUND_LAYER

	# Distant twin waterfall pouring into the emerald plunge pool north of the pavilion.
	_waterfall = director.add_source("selva_waterfall", &"Ambience", Vector3(0.75, 1.0, -26.8), -8, true)
	_waterfall.unit_size = 18.0

	var spread := Node3D.new()
	spread.name = "JungleSpread"
	director.add_child(spread)

	# Wide emerald river murmur flowing across the north gorge & around the east flank.
	_river = director.add_window_bed(spread, "selva_river", Vector3(0.0, -1.5, -14.0), RIVER_SPAN)
	_rain = director.add_window_bed(spread, "selva_rain_roof", Vector3(-6.0, 5.4, 0.0), RIVER_SPAN)

	# The pavilion is open. Keep the canopy off the glass low-pass and give
	# each recording one tree so the window spread never echoes a bird call.
	_jungle_day = director.add_source("selva_jungle_day", &"Ambience", Vector3(-19, 7, -12), -80, true)
	_jungle_day.unit_size = 12.0
	_birds = director.add_source("selva_birds", &"Ambience", Vector3(11, 6, 11), -80, true)
	_birds.unit_size = 10.0
	_jungle_night = director.add_source("selva_jungle_night", &"Ambience", Vector3(-3, 4, 13), -80, true)
	_jungle_night.unit_size = 14.0
	_wind = director.add_source("selva_wind", &"Ambience", Vector3(-13, 8, 10), -80, true)
	_wind.unit_size = 12.0

	_thunder = director.add_source("selva_thunder", &"Glass", Vector3(2, 9, -22), -8)
	_thunder.unit_size = 16.0
	weather.lightning.connect(_rumble)
	advance(0.0)


func _rumble() -> void:
	if not _weather.reduce_flashes and AudioDirector.has_output():
		_thunder.play()


func advance(_delta: float) -> void:
	var day := _clock.daylight
	var rain := _weather.rain
	var canopy_duck := lerpf(1.0, 0.45, rain)
	_waterfall.volume_db = lerpf(-9.0, -6.0, rain)
	_director.set_bed_gain(_river, db_to_linear(lerpf(-11.0, -8.0, rain)))
	_jungle_day.volume_linear = db_to_linear(-13.0) * day * canopy_duck
	_birds.volume_linear = db_to_linear(-14.0) * day * canopy_duck
	_jungle_night.volume_linear = db_to_linear(-12.0) * (1.0 - day) * canopy_duck
	_wind.volume_db = lerpf(-11.0, -7.0, rain)
	_director.set_bed_gain(_rain, rain * 0.65)
	if _weather.reduce_flashes and _thunder.playing:
		_thunder.stop()


func _exit_tree() -> void:
	if _weather and _weather.lightning.is_connected(_rumble):
		_weather.lightning.disconnect(_rumble)
