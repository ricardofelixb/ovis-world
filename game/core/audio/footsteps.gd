extends Node

## Recorded steps in sneakers on each floor. art/audio/footsteps/cut.py cuts them.

const AudioDirector = preload("res://core/audio/audio_director.gd")

const STEMS := "res://core/audio/stems/"
const POOL_SIZE := 4
const VARIATIONS_PER_FOOT := 4
const SURFACES: PackedStringArray = ["oak", "travertine", "rug"]
const DEFAULT_SURFACE := "oak"
const GAIT_WALK := &"walk"
const GAIT_SPRINT := &"sprint"
const WALK_INTENSITY := 0.55
const SPRINT_THRESHOLD := 0.7


static var _shared_banks: Dictionary = {}

var last_surface := ""
var last_gait: StringName = &""
var last_foot := -1
var last_variation := -1
var last_stream: AudioStreamWAV
var last_volume_db := -80.0
var last_pitch_scale := 1.0
var last_voice: AudioStreamPlayer

var _banks: Dictionary = {}
var _voices: Array[AudioStreamPlayer] = []
var _voice_cursor := 0
var _next_foot := 0
var _last_index: Dictionary[String, int] = {}
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	name = "Footsteps"
	_rng.randomize()
	if _shared_banks.is_empty():
		_shared_banks = _build_banks()
	_banks = _shared_banks
	for i in POOL_SIZE:
		var player := AudioStreamPlayer.new()
		player.name = "StepVoice%d" % i
		player.bus = &"Foley"
		add_child(player)
		_voices.append(player)


func has_surface(surface: String) -> bool:
	return surface in SURFACES


func voices() -> Array[AudioStreamPlayer]:
	return _voices.duplicate()


func active_playback_count() -> int:
	var count := 0
	for player: AudioStreamPlayer in _voices:
		if player.has_stream_playback():
			count += 1
	return count


func bank(surface: String, gait: StringName = GAIT_WALK) -> Array[AudioStreamWAV]:
	var key := surface if has_surface(surface) else DEFAULT_SURFACE
	var gait_dict: Dictionary = _banks[key]
	var feet: Array = gait_dict[GAIT_SPRINT if gait == GAIT_SPRINT else GAIT_WALK]
	var combined: Array[AudioStreamWAV] = []
	for foot_idx in 2:
		var foot_list: Array = feet[foot_idx]
		for clip: AudioStreamWAV in foot_list:
			combined.append(clip)
	return combined


# Pass the landing foot, 0 left or 1 right, to stay in step with the camera.
func play(surface: String, intensity := WALK_INTENSITY, landing := -1) -> AudioStreamPlayer:
	var resolved := surface if has_surface(surface) else DEFAULT_SURFACE
	var clamped := clampf(intensity, 0.0, 1.0)
	var gait: StringName = GAIT_SPRINT if clamped >= SPRINT_THRESHOLD else GAIT_WALK
	var foot := landing if landing in [0, 1] else _next_foot
	_next_foot = 1 - foot

	var gait_dict: Dictionary = _banks[resolved]
	var feet: Array = gait_dict[gait]
	var foot_clips: Array = feet[foot]
	var history_key := "%s:%s:%d" % [resolved, String(gait), foot]
	var prev_idx: int = _last_index.get(history_key, -1)
	var idx := _pick_variant(foot_clips.size(), prev_idx)
	_last_index[history_key] = idx
	var clip: AudioStreamWAV = foot_clips[idx]

	var base_db: float
	var base_pitch: float
	if clamped <= WALK_INTENSITY:
		var t := clamped / WALK_INTENSITY
		base_db = lerpf(-22.0, -15.5, t)
		base_pitch = lerpf(0.96, 1.0, t)
	else:
		var t := (clamped - WALK_INTENSITY) / (1.0 - WALK_INTENSITY)
		base_db = lerpf(-15.5, -11.7, t)
		base_pitch = lerpf(1.0, 1.02, t)

	var volume_db := base_db + _rng.randf_range(-0.65, 0.65)
	var pitch_scale := base_pitch + _rng.randf_range(-0.02, 0.02)
	var voice := _next_voice()
	voice.stream = clip
	voice.volume_db = volume_db
	voice.pitch_scale = pitch_scale
	if AudioDirector.has_output():
		voice.play()

	last_surface = resolved
	last_gait = gait
	last_foot = foot
	last_variation = idx
	last_stream = clip
	last_volume_db = volume_db
	last_pitch_scale = pitch_scale
	last_voice = voice
	return voice


func _pick_variant(count: int, previous: int) -> int:
	if count <= 1:
		return 0
	if previous < 0:
		return _rng.randi_range(0, count - 1)
	var pick := _rng.randi_range(0, count - 2)
	return pick + 1 if pick >= previous else pick


func _next_voice() -> AudioStreamPlayer:
	for offset in _voices.size():
		var idx := (_voice_cursor + offset) % _voices.size()
		if not _voices[idx].playing:
			_voice_cursor = (idx + 1) % _voices.size()
			return _voices[idx]
	var player := _voices[_voice_cursor]
	_voice_cursor = (_voice_cursor + 1) % _voices.size()
	return player


static func _build_banks() -> Dictionary:
	var banks: Dictionary = {}
	for surface: String in SURFACES:
		var gait_map: Dictionary = {}
		for gait: StringName in [GAIT_WALK, GAIT_SPRINT]:
			var feet: Array = []
			for side: String in ["l", "r"]:
				var clips: Array[AudioStreamWAV] = []
				for i in VARIATIONS_PER_FOOT:
					clips.append(_load_stem("step_%s_%s_%s%d.wav" % [
						surface, "run" if gait == GAIT_SPRINT else "walk", side, i + 1]))
				feet.append(clips)
			gait_map[gait] = feet
		banks[surface] = gait_map
	return banks


static func _load_stem(filename: String) -> AudioStreamWAV:
	var path := STEMS + filename
	if not OS.has_feature("editor"):
		return load(path) as AudioStreamWAV
	return AudioStreamWAV.load_from_file(path)
