extends Node3D

## Spatialized, quiet ASMR-style mechanical keyboard ambience for working desks.
## Plays real CC0 creamy mechanical keystroke recordings in natural human word
## bursts synced to each desk's live typing animation, routed through Ambience
## so speech sidechain and seated ducking apply automatically.

const AudioDirector = preload("res://core/audio/audio_director.gd")
const Occlusion = preload("occlusion.gd")
const SessionState = preload("res://core/session.gd")

const STEMS := "res://core/audio/stems/"
const RATE := 48000
const POOL_SIZE := 6
const ALPHA_VARIANTS := 8
const SPACE_VARIANTS := 2
const ENTER_VARIANTS := 2
const MAX_AUDIBLE_DESKS := 2
const MAX_DISTANCE := 13.5
const MIN_ROOM_GAP := 0.055
const BASE_DB := -10.5
# Keys already roll off below the glass cutoff used for speech.
const KEY_CUTOFF_HZ: Array[float] = [2800.0, 1600.0, 1100.0]

class Typist extends RefCounted:
	var key := ""
	var pitch_bias := 1.0
	var speed_bias := 1.0
	var db_bias := 0.0
	var next_in := 0.0
	var chars_left := 5
	var last_alpha := -1
	var was_typing := false
	var rng := RandomNumberGenerator.new()

	func configure(agent_key: String) -> void:
		key = agent_key
		var h := int(agent_key.hash())
		var trait_rng := RandomNumberGenerator.new()
		trait_rng.seed = h ^ 0x3b719d
		pitch_bias = trait_rng.randf_range(0.94, 1.06)
		speed_bias = trait_rng.randf_range(0.86, 1.16)
		db_bias = trait_rng.randf_range(-1.2, 0.8)
		rng.seed = h ^ (int(Time.get_ticks_usec()) * 2654435761)
		chars_left = rng.randi_range(3, 8)
		next_in = rng.randf_range(0.06, 0.24)
		last_alpha = -1
		was_typing = false

class ActiveDesk extends RefCounted:
	var typist: Typist
	var pos: Vector3
	var dist: float
	var burst_end: bool

	func _init(t: Typist, p: Vector3, d: float, end_flag: bool) -> void:
		typist = t
		pos = p
		dist = d
		burst_end = end_flag


static var _shared_bank: Dictionary[StringName, Array] = {}

var stroke_count := 0
var reset_count := 0
var last_agent_key := ""
var last_kind: StringName = &""
var last_stream: AudioStreamWAV
var last_pitch := 1.0
var last_volume_db := -80.0
var last_position := Vector3.ZERO

var _session: SessionState
var _binder: Node
var _bank: Dictionary[StringName, Array] = {}
var _voices: Array[AudioStreamPlayer3D] = []
var _voice_cursor := 0
var _typists: Dictionary[String, Typist] = {}
var _room_cooldown := 0.0
var _last_room_alpha := -1
var _floor := 0


func _init() -> void:
	name = "RoomTyping"
	if _shared_bank.is_empty():
		_shared_bank = _build_bank()
	_bank = _shared_bank
	for i in POOL_SIZE:
		var player := AudioStreamPlayer3D.new()
		player.name = "KeyVoice%d" % i
		player.bus = &"Ambience"
		player.area_mask = AudioDirector.SOUND_LAYER
		player.unit_size = 3.2
		player.max_distance = MAX_DISTANCE
		player.max_db = -4.0
		player.volume_db = BASE_DB
		player.attenuation_filter_cutoff_hz = KEY_CUTOFF_HZ[Occlusion.Barrier.CLEAR]
		player.attenuation_filter_db = -10.0
		add_child(player)
		_voices.append(player)


func bind(session: SessionState, binder: Node) -> void:
	if is_instance_valid(_binder) and _binder.has_signal("changed") and _binder.is_connected("changed", _on_binder_changed):
		_binder.disconnect("changed", _on_binder_changed)
	_session = session
	_binder = binder
	_floor = _current_floor()
	if is_instance_valid(_binder) and _binder.has_signal("changed"):
		_binder.connect("changed", _on_binder_changed)


func _current_floor() -> int:
	if not is_instance_valid(_binder):
		return 0
	var raw: Variant = _binder.get("current_floor")
	if raw is int:
		var floor_num: int = raw
		return floor_num
	return 0


func _on_binder_changed() -> void:
	var floor_now := _current_floor()
	if floor_now != _floor:
		_floor = floor_now
		_reset_floor()


func _reset_floor() -> void:
	for voice: AudioStreamPlayer3D in _voices:
		voice.stop()
	_typists.clear()
	_room_cooldown = 0.0
	_last_room_alpha = -1
	reset_count += 1


func clips(kind: StringName) -> Array[AudioStreamWAV]:
	var result: Array[AudioStreamWAV] = []
	if _bank.has(kind):
		var list: Array = _bank[kind]
		result.assign(list)
	return result


func voices() -> Array[AudioStreamPlayer3D]:
	return _voices.duplicate()


func _exit_tree() -> void:
	if is_instance_valid(_binder) and _binder.has_signal("changed") and _binder.is_connected("changed", _on_binder_changed):
		_binder.disconnect("changed", _on_binder_changed)
	for voice: AudioStreamPlayer3D in _voices:
		voice.stop()


func _process(delta: float) -> void:
	advance(minf(delta, 0.1))


func advance(delta: float) -> void:
	if delta <= 0.0 or not is_inside_tree() or not _session or not is_instance_valid(_binder):
		return
	if _session.reduced_motion:
		_clear_active_flags()
		return
	var floor_now := _current_floor()
	if floor_now != _floor:
		_floor = floor_now
		_reset_floor()
		return
	var camera := get_viewport().get_camera_3d()
	if not camera:
		return
	_room_cooldown = maxf(0.0, _room_cooldown - delta)
	var listener := camera.global_position
	var stations_var: Variant = _binder.get("stations")
	if not stations_var is Array:
		return
	var stations: Array = stations_var
	var focused := _session.focused_agent_key
	var live_keys: Dictionary[String, bool] = {}
	var active_desks: Array[ActiveDesk] = []
	for raw_station: Variant in stations:
		if not raw_station is Object:
			continue
		var station: Object = raw_station
		var key: String = str(station.get("key"))
		if key.is_empty():
			continue
		live_keys[key] = true
		var typist := _typist_for(key)
		var desk_var: Variant = station.get("desk")
		var cues_var: Variant = station.get("cues")
		if not (desk_var is Node3D) or not (cues_var is Object):
			typist.was_typing = false
			continue
		var desk: Node3D = desk_var
		var cues: Object = cues_var
		if not is_instance_valid(desk) or not desk.is_inside_tree():
			typist.was_typing = false
			continue
		var burst_flag: Variant = cues.call("is_typing_burst")
		var typing_now: bool = (burst_flag == true) and key != focused
		var pos := _keyboard_position(desk)
		var dist := listener.distance_to(pos)
		if dist > MAX_DISTANCE:
			typist.was_typing = typing_now
			continue
		var steam_flag: Variant = cues.get("steam")
		if typing_now:
			active_desks.append(ActiveDesk.new(typist, pos, dist, false))
		elif typist.was_typing and key != focused and steam_flag == true \
				and not cues.call("hands_off_keys") and typist.rng.randf() < 0.45:
			# Soft cushioned return key as a natural typing burst finishes.
			active_desks.append(ActiveDesk.new(typist, pos, dist, true))
		typist.was_typing = typing_now
	for stale_key: String in _typists.keys():
		if not live_keys.has(stale_key):
			_typists.erase(stale_key)
	if active_desks.is_empty():
		return
	active_desks.sort_custom(func(a: ActiveDesk, b: ActiveDesk) -> bool: return a.dist < b.dist)
	var audible := mini(MAX_AUDIBLE_DESKS, active_desks.size())
	var crowd_trim := -2.0 if audible > 1 else 0.0
	var focus_trim := -3.0 if not focused.is_empty() else 0.0
	for i in audible:
		var entry: ActiveDesk = active_desks[i]
		var typist: Typist = entry.typist
		var pos: Vector3 = entry.pos
		if entry.burst_end:
			if _room_cooldown <= 0.0:
				_play(typist, &"enter", pos, listener, crowd_trim + focus_trim - 0.8)
				_room_cooldown = MIN_ROOM_GAP
			continue
		typist.next_in -= delta
		if typist.next_in > 0.0:
			continue
		if _room_cooldown > 0.0:
			typist.next_in = _room_cooldown + typist.rng.randf_range(0.012, 0.038)
			continue
		var kind: StringName = &"alpha"
		var accent_db := 0.0
		if typist.chars_left <= 0:
			kind = &"space"
			accent_db = 0.6
			typist.chars_left = typist.rng.randi_range(4, 9)
			typist.next_in = typist.rng.randf_range(0.15, 0.28) * typist.speed_bias
			if typist.rng.randf() < 0.16:
				typist.next_in += typist.rng.randf_range(0.18, 0.34)
		else:
			typist.chars_left -= 1
			var fast_pair := typist.rng.randf() < 0.32
			accent_db = -1.1 if fast_pair else typist.rng.randf_range(-1.4, 0.5)
			typist.next_in = (typist.rng.randf_range(0.078, 0.122) if fast_pair else typist.rng.randf_range(0.115, 0.185)) * typist.speed_bias
		_play(typist, kind, pos, listener, crowd_trim + focus_trim + accent_db)
		_room_cooldown = MIN_ROOM_GAP


func _clear_active_flags() -> void:
	for typist: Typist in _typists.values():
		typist.was_typing = false


func _typist_for(key: String) -> Typist:
	if _typists.has(key):
		return _typists[key]
	var t := Typist.new()
	t.configure(key)
	_typists[key] = t
	return t


static func _keyboard_position(desk: Node3D) -> Vector3:
	var kb := desk.get_node_or_null("keyboard") as Node3D
	return kb.global_position if kb else desk.global_position + Vector3.UP * 0.78


func _play(typist: Typist, kind: StringName, pos: Vector3, listener: Vector3, trim_db: float) -> void:
	var bank_list: Array = _bank[kind]
	var idx := 0
	if kind == &"alpha" and bank_list.size() > 1:
		var choices: Array[int] = []
		for i in bank_list.size():
			if i != typist.last_alpha and i != _last_room_alpha:
				choices.append(i)
		idx = choices[typist.rng.randi_range(0, choices.size() - 1)] if not choices.is_empty() else 0
		typist.last_alpha = idx
		_last_room_alpha = idx
	else:
		idx = typist.rng.randi_range(0, bank_list.size() - 1)
	var clip: AudioStreamWAV = bank_list[idx]
	var pitch := typist.pitch_bias * typist.rng.randf_range(0.968, 1.032)
	var vol_db := BASE_DB + typist.db_bias + trim_db + typist.rng.randf_range(-0.9, 0.9)
	var barrier := Occlusion.between(listener, pos)
	vol_db += Occlusion.GAIN_DB[barrier]
	var voice := _next_voice()
	voice.attenuation_filter_cutoff_hz = KEY_CUTOFF_HZ[barrier]
	voice.global_position = pos
	voice.stream = clip
	voice.pitch_scale = pitch
	voice.volume_db = vol_db
	if AudioDirector.has_output():
		voice.play()
	stroke_count += 1
	last_agent_key = typist.key
	last_kind = kind
	last_stream = clip
	last_pitch = pitch
	last_volume_db = vol_db
	last_position = pos


func _next_voice() -> AudioStreamPlayer3D:
	for offset in _voices.size():
		var idx := (_voice_cursor + offset) % _voices.size()
		if not _voices[idx].playing:
			_voice_cursor = (idx + 1) % _voices.size()
			return _voices[idx]
	var player := _voices[_voice_cursor]
	_voice_cursor = (_voice_cursor + 1) % _voices.size()
	return player


static func _build_bank() -> Dictionary[StringName, Array]:
	var alphas: Array[AudioStreamWAV] = []
	for i in ALPHA_VARIANTS:
		alphas.append(_load_stem("asmr_alpha_%d.wav" % (i + 1)))
	var spaces: Array[AudioStreamWAV] = []
	for i in SPACE_VARIANTS:
		spaces.append(_load_stem("asmr_space_%d.wav" % (i + 1)))
	var enters: Array[AudioStreamWAV] = []
	for i in ENTER_VARIANTS:
		enters.append(_load_stem("asmr_enter_%d.wav" % (i + 1)))
	var out: Dictionary[StringName, Array] = {&"alpha": alphas, &"space": spaces, &"enter": enters}
	return out


static func _load_stem(filename: String) -> AudioStreamWAV:
	var path := STEMS + filename
	if not OS.has_feature("editor"):
		return load(path) as AudioStreamWAV
	return AudioStreamWAV.load_from_file(path)
