extends Node3D

const Contract = preload("res://core/world_contract.gd")
const SOUND_LAYER := 1 << 16
const Weather = preload("res://worlds/meridian/weather.gd")
const TimeOfDay = preload("res://worlds/meridian/time_of_day.gd")
const STEMS := "res://core/audio/stems/"
var _weather: Weather
var _clock: TimeOfDay
var _rain: AudioStreamPlayer3D
var _city: AudioStreamPlayer3D
var _train: AudioStreamPlayer3D
var _thunder: AudioStreamPlayer3D
var _train_in := randf_range(540, 840)


func _source(stem: String, bus: StringName, point: Vector3, db: float, bed := false) -> AudioStreamPlayer3D:
	var player := AudioStreamPlayer3D.new()
	player.name = stem
	player.bus = bus
	player.unit_size = 5.0
	player.max_db = 0
	player.volume_db = db
	player.position = point
	add_child(player, true)
	var path := STEMS + stem + (".ogg" if bed else ".wav")
	if not OS.has_feature("editor"):
		player.stream = load(path)
	elif bed:
		player.stream = AudioStreamOggVorbis.load_from_file(path)
	else:
		player.stream = AudioStreamWAV.load_from_file(path)
	if bed:
		(player.stream as AudioStreamOggVorbis).loop = true
		player.play()
	return player


func _zone(anchor: Node3D, size: Vector3, send: float) -> void:
	var area := Area3D.new()
	area.collision_layer = SOUND_LAYER
	area.collision_mask = 0
	area.reverb_bus_enabled = true
	area.reverb_bus_name = &"Reflections"
	area.reverb_bus_amount = send
	add_child(area)
	area.global_position = anchor.global_position
	var volume := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	volume.shape = box
	area.add_child(volume)


func mount(room: Node3D, weather: Weather, clock: TimeOfDay) -> void:
	_weather = weather
	_clock = clock
	_zone(Contract.find_anchor(room, "sound_zone_lobby"), Vector3(4, 4, 6), 0.26)
	_zone(Contract.find_anchor(room, "sound_zone_board"), Vector3(22, 4, 6), 0.12)
	_zone(Contract.find_anchor(room, "sound_zone_niche"), Vector3(4, 4, 6), 0.19)
	_source("room_hvac", &"Ambience", Vector3(2, 3, 0), -1, true)
	_source("server_fans", &"Ambience", Contract.find_anchor(room, "rack").global_position + Vector3.UP, -9, true)
	_city = _source("distant_city", &"Glass", Vector3(-2, 1, -7), -6, true)
	_rain = _source("rain_glass", &"Glass", Vector3(5, 2, -7), -80, true)
	var beacon := _source("room_hvac", &"Glass", Vector3(-6, 6, -8), -17, true)
	beacon.pitch_scale = 1.7
	_train = _source("passing_train", &"Glass", Vector3(-4, 0, -8), -10)
	# Use only the low rumble of the pass, stretched and well below the rain.
	_thunder = _source("passing_train", &"Glass", Vector3(4, 6, -9), -21)
	_thunder.pitch_scale = 0.45
	weather.lightning.connect(_rumble)
	_process(0)


func _rumble() -> void:
	if not _weather.reduce_flashes:
		_thunder.play()


func _process(delta: float) -> void:
	_rain.volume_linear = _weather.rain * 0.82
	_city.volume_db = lerpf(-9, -2, _clock.daylight)
	if _weather.reduce_flashes and _thunder.playing:
		_thunder.stop()
	_train_in -= delta
	if _train_in <= 0:
		_train.play()
		_train_in = randf_range(540, 840)
