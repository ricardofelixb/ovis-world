extends Node

const Contract = preload("res://core/world_contract.gd")
const AudioDirector = preload("res://core/audio/audio_director.gd")
const Weather = preload("res://worlds/shared/weather.gd")
const TimeOfDay = preload("res://worlds/shared/time_of_day.gd")

const WINDOW_SPAN := 38.0
const HEARTH_POS := Vector3(-15.50, 0.74, 5.74)
const CHIME_STEM := "res://core/audio/stems/costa_chime.ogg"

var _director: AudioDirector
var _weather: Weather
var _clock: TimeOfDay
var _hearth: AudioStreamPlayer3D
var _surf: Array[AudioStreamPlayer3D] = []
var _breeze: Array[AudioStreamPlayer3D] = []
var _squall: Array[AudioStreamPlayer3D] = []
var _open_air := 0.0
var _night_air: AudioStreamPlayer3D
var _chime: AudioStreamPlayer3D


func mount(director: AudioDirector, room: Node3D, weather: Weather, clock: TimeOfDay) -> void:
	name = "Ambience"
	_director = director
	_weather = weather
	_clock = clock

	var rack := Contract.find_anchor(room, "rack").global_position + Vector3.UP
	director.add_source("server_fans", &"Ambience", rack, -19, true).area_mask = AudioDirector.SOUND_LAYER

	# Cycladic arched fireplace olive-wood crackle anchored inside the west firebox.
	_hearth = director.add_source("costa_hearth", &"Ambience", HEARTH_POS, -9.5, true)
	_hearth.unit_size = 7.2
	_hearth.panning_strength = 1.4
	_hearth.area_mask = AudioDirector.SOUND_LAYER

	var spread := Node3D.new()
	spread.name = "CoastalSpread"
	director.add_child(spread)

	# Panoramic north terrace beds: turquoise cove surf below the cliff, cypress breeze & coastal squall.
	_surf = director.add_window_bed(spread, "costa_surf", Vector3(0.0, 0.8, -9.8), WINDOW_SPAN)
	_breeze = director.add_window_bed(spread, "costa_breeze", Vector3(0.0, 2.4, -7.8), WINDOW_SPAN)
	_squall = director.add_window_bed(spread, "costa_squall", Vector3(0.0, 2.6, -7.4), WINDOW_SPAN)

	# Warm Mediterranean night crickets & still bay air outside the panoramic bay window.
	_night_air = _exterior("costa_night", Vector3(0.0, 3.6, -13.5), 14.5)

	# Ceramic coastal wind-chime loaded directly as non-looping OggVorbis without touching core AudioDirector.
	_chime = AudioStreamPlayer3D.new()
	_chime.name = "costa_chime"
	_chime.bus = &"Glass"
	_chime.unit_size = 14.0
	_chime.max_db = 0.0
	_chime.volume_db = -14.0
	_chime.position = Vector3(0.0, 3.2, -6.5)
	director.add_child(_chime, true)
	var chime_stream: AudioStreamOggVorbis = (
		AudioStreamOggVorbis.load_from_file(CHIME_STEM)
		if OS.has_feature("editor")
		else load(CHIME_STEM) as AudioStreamOggVorbis
	)
	if chime_stream:
		chime_stream.loop = false
		_chime.stream = chime_stream

	weather.lightning.connect(_on_gust_chime)
	advance(0.0)


func _exterior(stem: String, point: Vector3, reach: float) -> AudioStreamPlayer3D:
	var source := _director.add_source(stem, &"Ambience", point, -80, true)
	source.unit_size = reach
	source.panning_strength = 1.65
	source.attenuation_filter_db = -8.0
	return source


func _on_gust_chime() -> void:
	if not _weather.reduce_flashes and _chime and _chime.stream and AudioDirector.has_output():
		_chime.play()


func advance(delta: float) -> void:
	# Let the cove in through the central opening, not through fixed panes.
	var camera := _director.get_viewport().get_camera_3d()
	var exposure := 0.0
	if camera:
		var ear := camera.global_position
		var arch := 1.0 - smoothstep(0.5, 1.8, absf(ear.x))
		exposure = lerpf(arch, 1.0, smoothstep(6.2, 6.75, -ear.z)) * smoothstep(4.9, 7.3, -ear.z)
	_open_air = lerpf(_open_air, exposure, 1.0 - exp(-5.0 * delta))
	var day := _clock.daylight
	var storm := _weather.rain
	var calm_duck := lerpf(1.0, 0.38, storm)

	_hearth.volume_db = lerpf(-8.2, -11.5, day)
	_director.set_bed_gain(_surf, db_to_linear(-10.5 + 4.5 * _open_air) * lerpf(0.82, 1.22, storm))
	_director.set_bed_gain(_breeze, db_to_linear(-13.2 + 3.0 * _open_air) * calm_duck)
	_director.set_bed_gain(_squall, storm * 0.72)
	_night_air.volume_linear = db_to_linear(-12.2) * (1.0 - day) * calm_duck
	if _weather.reduce_flashes and _chime and _chime.playing:
		_chime.stop()


func _exit_tree() -> void:
	if _weather and _weather.lightning.is_connected(_on_gust_chime):
		_weather.lightning.disconnect(_on_gust_chime)
