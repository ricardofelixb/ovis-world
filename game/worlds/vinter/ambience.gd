extends Node

const Contract = preload("res://core/world_contract.gd")
const AudioDirector = preload("res://core/audio/audio_director.gd")
const Weather = preload("res://worlds/shared/weather.gd")
const TimeOfDay = preload("res://worlds/shared/time_of_day.gd")

const Floor = preload("floor.gd")
const WINDOW_SPAN := 38.0
const HEARTH_POS := Vector3(-15.50, 0.72, 5.72)
const STOVE_POS := Vector3(16.05, 0.56, -4.15)
const CHIME_STEM := "res://core/audio/stems/vinter_chime.ogg"

var _director: AudioDirector
var _weather: Weather
var _clock: TimeOfDay
var _hearth: AudioStreamPlayer3D
var _stove: AudioStreamPlayer3D
var _brazier: AudioStreamPlayer3D
var _porch_calm: AudioStreamPlayer3D
var _porch_storm: AudioStreamPlayer3D
var _exposure := 0.0
var _wind_calm: Array[AudioStreamPlayer3D] = []
var _blizzard: Array[AudioStreamPlayer3D] = []
var _night_air: AudioStreamPlayer3D
var _timber: AudioStreamPlayer3D
var _chime: AudioStreamPlayer3D


func mount(director: AudioDirector, room: Node3D, weather: Weather, clock: TimeOfDay) -> void:
	name = "Ambience"
	_director = director
	_weather = weather
	_clock = clock

	var rack := Contract.find_anchor(room, "rack").global_position + Vector3.UP
	director.add_source("server_fans", &"Ambience", rack, -19, true).area_mask = AudioDirector.SOUND_LAYER

	# Primary roaring stone hearth crackle anchored directly inside the west fireplace firebox.
	_hearth = director.add_source("vinter_hearth", &"Ambience", HEARTH_POS, -8.5, true)
	_hearth.unit_size = 7.5
	_hearth.panning_strength = 1.4
	_hearth.area_mask = AudioDirector.SOUND_LAYER

	# Secondary softer cast-iron wood stove crackle in Glacier Hall's east pine nook (decorrelated pitch & phase).
	_stove = _hearth.duplicate() as AudioStreamPlayer3D
	_stove.name = "vinter_stove"
	_stove.position = STOVE_POS
	_stove.unit_size = 5.2
	_stove.volume_db = -14.0
	_stove.pitch_scale = 1.07
	director.add_child(_stove, true)
	if AudioDirector.has_output():
		_stove.play(7.3)

	_brazier = _hearth.duplicate() as AudioStreamPlayer3D
	_brazier.name = "vinter_brazier"
	_brazier.position = Floor.FIRE
	_brazier.unit_size = 2.3
	_brazier.pitch_scale = 0.94
	_brazier.max_distance = 10.0
	director.add_child(_brazier, true)
	if AudioDirector.has_output():
		_brazier.play(3.1)

	var spread := Node3D.new()
	spread.name = "AlpineSpread"
	director.add_child(spread)

	# Panoramic north window alpine breeze & blizzard snowstorm beds.
	_wind_calm = director.add_window_bed(spread, "vinter_wind_calm", Vector3(0.0, 2.2, -7.2), WINDOW_SPAN)
	_blizzard = director.add_window_bed(spread, "vinter_blizzard", Vector3(0.0, 2.6, -7.4), WINDOW_SPAN)

	# Dry voices outside the railing; leave the indoor Glass bus untouched.
	_porch_calm = _porch_voice(_wind_calm[0], "porch_calm")
	_porch_storm = _porch_voice(_blizzard[0], "porch_storm")

	# Still starry arctic night bed outside the lake panorama & subtle cathedral cedar truss creaks.
	_night_air = _exterior("vinter_night", Vector3(0.0, 4.0, -14.0), 14.0)
	_timber = _exterior("vinter_timber", Vector3(-6.0, 5.2, 0.0), 12.0)
	_timber.area_mask = AudioDirector.SOUND_LAYER

	# Delicate frosty wind-chime cue loaded directly as non-looping OggVorbis without touching core AudioDirector.
	_chime = AudioStreamPlayer3D.new()
	_chime.name = "vinter_chime"
	_chime.bus = &"Glass"
	_chime.unit_size = 14.0
	_chime.max_db = 0.0
	_chime.volume_db = -14.0
	_chime.position = Vector3(0.0, 3.2, -6.4)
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


func _porch_voice(bed: AudioStreamPlayer3D, label: String) -> AudioStreamPlayer3D:
	var voice := bed.duplicate() as AudioStreamPlayer3D
	voice.name = label
	voice.bus = &"Ambience"
	voice.position = Vector3(3, 2.5, -14)
	voice.panning_strength = 0.55
	_director.add_child(voice)
	if AudioDirector.has_output():
		voice.play(1.7)
	return voice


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
	var day := _clock.daylight
	var storm := _weather.rain
	var calm_duck := lerpf(1.0, 0.35, storm)

	_hearth.volume_db = lerpf(-7.5, -9.2, day)
	_stove.volume_db = lerpf(-13.2, -15.0, day)
	var camera := _director.get_viewport().get_camera_3d()
	var outside := 0.0
	if camera:
		var eye := camera.global_position
		var opening := 1.0 - smoothstep(0.75, 1.45, absf(eye.x - 1.135))
		outside = smoothstep(5.25, 7.25, -eye.z) * maxf(opening, smoothstep(6.2, 6.95, -eye.z))
	_exposure = lerpf(_exposure, outside, 1.0 - exp(-9.0 * delta))
	_brazier.volume_db = lerpf(-32.0, -10.5, _exposure)
	var breeze := db_to_linear(-12.5) * calm_duck
	var glass := 1.0 - 0.75 * _exposure
	_director.set_bed_gain(_wind_calm, breeze * glass)
	_director.set_bed_gain(_blizzard, storm * 0.72 * glass)
	_porch_calm.volume_linear = breeze * 1.45 * _exposure
	_porch_storm.volume_linear = storm * 0.68 * _exposure
	_night_air.volume_linear = db_to_linear(-13.0) * (1.0 - day) * calm_duck
	_timber.volume_linear = db_to_linear(-18.5) * (0.65 + 0.35 * (1.0 - day) + 0.25 * storm)
	if _weather.reduce_flashes and _chime and _chime.playing:
		_chime.stop()


func _exit_tree() -> void:
	if _weather and _weather.lightning.is_connected(_on_gust_chime):
		_weather.lightning.disconnect(_on_gust_chime)
