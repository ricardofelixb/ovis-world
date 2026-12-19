extends Node

const AudioDirector = preload("res://core/audio/audio_director.gd")

const RATE := 32000
const POOL_SIZE := 4
const VARIATIONS_PER_FOOT := 3
const SURFACES: PackedStringArray = ["oak", "travertine", "rug"]
const DEFAULT_SURFACE := "oak"
const GAIT_WALK := &"walk"
const GAIT_SPRINT := &"sprint"
const WALK_INTENSITY := 0.55
const SPRINT_THRESHOLD := 0.78


class Profile extends RefCounted:
	var walk_len: float
	var sprint_len: float
	var heel_imp_w: float
	var heel_imp_s: float
	var body_f0: float
	var body_f1: float
	var body_sweep: float
	var body_tau: float
	var body_gain: float
	var mode_freqs: PackedFloat32Array
	var mode_bws: PackedFloat32Array
	var mode_gains: PackedFloat32Array
	var trans_hp: float
	var trans_lp: float
	var trans_attack: float
	var trans_decay: float
	var trans_gain: float
	var scuff_hp: float
	var scuff_lp: float
	var scuff_gain: float
	var toe_delay_w: float
	var toe_delay_s: float
	var toe_force: float
	var toe_body_gain: float
	var toe_scuff_gain: float
	var toe_scuff_dur: float
	var refl_ms: PackedFloat32Array
	var refl_gain: float
	var refl_lp: float
	var target_peak: float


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


func play(surface: String, intensity := WALK_INTENSITY) -> AudioStreamPlayer:
	var resolved := surface if has_surface(surface) else DEFAULT_SURFACE
	var clamped := clampf(intensity, 0.0, 1.0)
	var gait: StringName = GAIT_SPRINT if clamped >= SPRINT_THRESHOLD else GAIT_WALK
	var foot := _next_foot
	_next_foot = 1 - _next_foot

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
		base_pitch = lerpf(0.93, 1.0, t)
	else:
		var t := (clamped - WALK_INTENSITY) / (1.0 - WALK_INTENSITY)
		base_db = lerpf(-15.5, -11.7, t)
		base_pitch = lerpf(1.0, 1.07, t)

	var volume_db := base_db + _rng.randf_range(-0.65, 0.65)
	var pitch_scale := base_pitch + _rng.randf_range(-0.025, 0.025)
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


static func _profile(surface: String) -> Profile:
	var p := Profile.new()
	if surface == "travertine":
		# Crisp dense mineral heel tap, short bright stone modes, stone-lobby reflections.
		p.walk_len = 0.23
		p.sprint_len = 0.18
		p.heel_imp_w = 0.0020
		p.heel_imp_s = 0.0014
		p.body_f0 = 155.0
		p.body_f1 = 108.0
		p.body_sweep = 0.008
		p.body_tau = 0.014
		p.body_gain = 0.22
		p.mode_freqs = PackedFloat32Array([460.0, 1380.0, 2850.0])
		p.mode_bws = PackedFloat32Array([125.0, 290.0, 540.0])
		p.mode_gains = PackedFloat32Array([0.26, 0.38, 0.36])
		p.trans_hp = 0.34
		p.trans_lp = 0.82
		p.trans_attack = 0.0002
		p.trans_decay = 0.0045
		p.trans_gain = 0.80
		p.scuff_hp = 0.32
		p.scuff_lp = 0.68
		p.scuff_gain = 0.11
		p.toe_delay_w = 0.048
		p.toe_delay_s = 0.028
		p.toe_force = 0.42
		p.toe_body_gain = 0.15
		p.toe_scuff_gain = 0.15
		p.toe_scuff_dur = 0.032
		p.refl_ms = PackedFloat32Array([9.2, 16.4, 28.5])
		p.refl_gain = 0.24
		p.refl_lp = 0.60
		p.target_peak = 0.82
	elif surface == "rug":
		# Soft muffled weight thump with gentle attack, fibrous brush, dry absorbed tail.
		p.walk_len = 0.27
		p.sprint_len = 0.22
		p.heel_imp_w = 0.0135
		p.heel_imp_s = 0.0095
		p.body_f0 = 86.0
		p.body_f1 = 52.0
		p.body_sweep = 0.022
		p.body_tau = 0.038
		p.body_gain = 0.76
		p.mode_freqs = PackedFloat32Array([118.0, 255.0, 560.0])
		p.mode_bws = PackedFloat32Array([68.0, 155.0, 340.0])
		p.mode_gains = PackedFloat32Array([0.38, 0.18, 0.06])
		p.trans_hp = 0.03
		p.trans_lp = 0.16
		p.trans_attack = 0.0065
		p.trans_decay = 0.024
		p.trans_gain = 0.30
		p.scuff_hp = 0.05
		p.scuff_lp = 0.22
		p.scuff_gain = 0.34
		p.toe_delay_w = 0.056
		p.toe_delay_s = 0.033
		p.toe_force = 0.48
		p.toe_body_gain = 0.42
		p.toe_scuff_gain = 0.36
		p.toe_scuff_dur = 0.056
		p.refl_ms = PackedFloat32Array([12.5, 19.8, 29.0])
		p.refl_gain = 0.05
		p.refl_lp = 0.15
		p.target_peak = 0.72
	else:
		# Warm hollow hardwood plank thud, woody sole contact, dry scuff, gentle timber reflection.
		p.walk_len = 0.25
		p.sprint_len = 0.20
		p.heel_imp_w = 0.0048
		p.heel_imp_s = 0.0030
		p.body_f0 = 136.0
		p.body_f1 = 86.0
		p.body_sweep = 0.014
		p.body_tau = 0.028
		p.body_gain = 0.58
		p.mode_freqs = PackedFloat32Array([215.0, 530.0, 1280.0])
		p.mode_bws = PackedFloat32Array([48.0, 95.0, 260.0])
		p.mode_gains = PackedFloat32Array([0.44, 0.30, 0.20])
		p.trans_hp = 0.16
		p.trans_lp = 0.48
		p.trans_attack = 0.0006
		p.trans_decay = 0.0075
		p.trans_gain = 0.42
		p.scuff_hp = 0.14
		p.scuff_lp = 0.36
		p.scuff_gain = 0.17
		p.toe_delay_w = 0.052
		p.toe_delay_s = 0.031
		p.toe_force = 0.46
		p.toe_body_gain = 0.34
		p.toe_scuff_gain = 0.22
		p.toe_scuff_dur = 0.044
		p.refl_ms = PackedFloat32Array([11.5, 18.2, 27.8])
		p.refl_gain = 0.16
		p.refl_lp = 0.34
		p.target_peak = 0.80
	return p


static func _build_banks() -> Dictionary:
	var banks: Dictionary = {}
	var surface_idx := 0
	for surface: String in SURFACES:
		var spec := _profile(surface)
		var gait_map: Dictionary = {}
		for sprint_flag in 2:
			var is_sprint := sprint_flag == 1
			var gait: StringName = GAIT_SPRINT if is_sprint else GAIT_WALK
			var feet: Array = [[], []]
			for foot in 2:
				var clips: Array[AudioStreamWAV] = []
				for variant in VARIATIONS_PER_FOOT:
					var seed_val := 101 + surface_idx * 97 + sprint_flag * 41 + foot * 19 + variant * 7
					clips.append(_synthesize_step(spec, is_sprint, foot, variant, seed_val))
				feet[foot] = clips
			gait_map[gait] = feet
		banks[surface] = gait_map
		surface_idx += 1
	return banks


static func _synthesize_step(spec: Profile, is_sprint: bool, foot: int, variant: int, seed_val: int) -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val

	var duration := (spec.sprint_len if is_sprint else spec.walk_len) * rng.randf_range(0.95, 1.05)
	var frames := roundi(duration * RATE)
	var dt := 1.0 / float(RATE)

	# Subtle left/right foot asymmetry in timbre, timing, and stereo placement.
	var foot_sign := -1.0 if foot == 0 else 1.0
	var foot_tone := 0.975 if foot == 0 else 1.025
	var pan := foot_sign * rng.randf_range(0.14, 0.19)
	var gain_l := sqrt(0.5 * (1.0 - pan)) * 1.41421356
	var gain_r := sqrt(0.5 * (1.0 + pan)) * 1.41421356

	# Heel & forefoot timing.
	var heel_imp := (spec.heel_imp_s if is_sprint else spec.heel_imp_w) * rng.randf_range(0.88, 1.12)
	var heel_imp_frames := maxi(1, roundi(heel_imp * RATE))
	var toe_delay := (spec.toe_delay_s if is_sprint else spec.toe_delay_w) + foot_sign * 0.002 + rng.randf_range(-0.0055, 0.0055)
	var toe_frame := maxi(1, roundi(toe_delay * RATE))
	var toe_imp := heel_imp * rng.randf_range(1.25, 1.45)
	var toe_imp_frames := maxi(1, roundi(toe_imp * RATE))
	var toe_force := spec.toe_force * (1.12 if is_sprint else 1.0) * rng.randf_range(0.88, 1.12)

	# Body low-end pitch-swept damped thud parameters.
	var body_f0 := spec.body_f0 * foot_tone * rng.randf_range(0.92, 1.08) * (1.08 if is_sprint else 1.0)
	var body_f1 := spec.body_f1 * foot_tone * rng.randf_range(0.92, 1.08)
	var body_sweep_mul := exp(-dt / spec.body_sweep)
	var body_tau := spec.body_tau * (0.78 if is_sprint else 1.0) * rng.randf_range(0.90, 1.12)
	var body_decay_mul := exp(-dt / body_tau)
	var toe_body_decay_mul := exp(-dt * 1.15 / body_tau)
	var body_gain := spec.body_gain * (1.15 if is_sprint else 1.0)
	var toe_body_gain := spec.toe_body_gain * (1.10 if is_sprint else 1.0)
	var body_attack := maxf(0.0012, heel_imp * 0.65)
	var toe_body_attack := maxf(0.002, toe_imp * 0.7)

	# 3 damped inharmonic floor modal resonators (biquad 2-pole).
	var spread := 0.88 + 0.12 * float(variant)
	var f0 := spec.mode_freqs[0] * foot_tone * rng.randf_range(0.90, 1.12) * spread * (1.05 if is_sprint else 1.0)
	var f1 := spec.mode_freqs[1] * foot_tone * rng.randf_range(0.89, 1.13)
	var f2 := spec.mode_freqs[2] * foot_tone * rng.randf_range(0.90, 1.12)
	var bw_scale := 1.15 if is_sprint else 1.0
	var r0 := exp(-PI * spec.mode_bws[0] * bw_scale * dt)
	var r1 := exp(-PI * spec.mode_bws[1] * bw_scale * dt)
	var r2 := exp(-PI * spec.mode_bws[2] * bw_scale * dt)
	var a1_0 := 2.0 * r0 * cos(TAU * f0 * dt)
	var a2_0 := -r0 * r0
	var b0_0 := (1.0 - r0) * 1.6
	var a1_1 := 2.0 * r1 * cos(TAU * f1 * dt)
	var a2_1 := -r1 * r1
	var b0_1 := (1.0 - r1) * 1.6
	var a1_2 := 2.0 * r2 * cos(TAU * f2 * dt)
	var a2_2 := -r2 * r2
	var b0_2 := (1.0 - r2) * 1.6
	var g0 := spec.mode_gains[0] * rng.randf_range(0.85, 1.15)
	var g1 := spec.mode_gains[1] * rng.randf_range(0.85, 1.15)
	var g2 := spec.mode_gains[2] * rng.randf_range(0.85, 1.15)

	# Broadband contact transient & scuff filter coefficients.
	var trans_hp := spec.trans_hp
	var trans_lp := clampf(spec.trans_lp * (1.12 if is_sprint else 1.0), 0.05, 0.95)
	var trans_attack := spec.trans_attack * (0.75 if is_sprint else 1.0)
	var trans_tau := spec.trans_decay * (0.78 if is_sprint else 1.0) * rng.randf_range(0.88, 1.14)
	var trans_decay_mul := exp(-dt / trans_tau)
	var toe_trans_decay_mul := exp(-dt * 0.85 / trans_tau)
	var trans_gain := spec.trans_gain * (1.18 if is_sprint else 1.0)

	var scuff_hp := spec.scuff_hp
	var scuff_lp := spec.scuff_lp
	var scuff_gain := spec.scuff_gain * rng.randf_range(0.85, 1.15)
	var scuff_decay_mul := exp(-dt / 0.026)
	var toe_scuff_gain := spec.toe_scuff_gain * rng.randf_range(0.85, 1.15)
	var toe_scuff_dur := spec.toe_scuff_dur * (0.72 if is_sprint else 1.0)
	var toe_scuff_decay_mul := exp(-dt / toe_scuff_dur)

	# Early reflection taps (stereo room imprint).
	var d1 := roundi((spec.refl_ms[0] + rng.randf_range(-0.8, 0.8)) * 0.001 * RATE)
	var d2 := roundi((spec.refl_ms[1] + rng.randf_range(-1.0, 1.0)) * 0.001 * RATE)
	var d3 := roundi((spec.refl_ms[2] + rng.randf_range(-1.4, 1.4)) * 0.001 * RATE)
	var refl_gain := spec.refl_gain
	var refl_lp := spec.refl_lp

	# Filter, resonator, and envelope states.
	var y0_1 := 0.0
	var y0_2 := 0.0
	var y1_1 := 0.0
	var y1_2 := 0.0
	var y2_1 := 0.0
	var y2_2 := 0.0
	var body_phase := 0.0
	var toe_phase := 0.0
	var e_body_sweep := 1.0
	var e_body := 1.0
	var e_trans := 1.0
	var e_scuff := 1.0
	var e_toe_sweep := 1.0
	var e_toe_body := 1.0
	var e_toe_trans := 1.0
	var e_toe_scuff := 1.0

	var tr_lp_st := 0.0
	var tr_hp_st := 0.0
	var sc_lp_l := 0.0
	var sc_hp_l := 0.0
	var sc_lp_r := 0.0
	var sc_hp_r := 0.0
	var rf_lp_l := 0.0
	var rf_lp_r := 0.0

	var dry := PackedFloat32Array()
	dry.resize(frames)
	var stereo := PackedFloat32Array()
	stereo.resize(frames * 2)

	var max_abs := 0.0001
	var fade_start := maxi(0, frames - roundi(0.008 * RATE))
	var heel_imp_inv := PI / float(heel_imp_frames)
	var toe_imp_inv := PI / float(toe_imp_frames)
	var body_df := body_f0 - body_f1
	var toe_f1 := body_f1 * 0.90
	var toe_df := body_f0 * 0.84 - toe_f1
	var tau_dt := TAU * dt
	var toe_trans_attack := trans_attack * 1.6

	for i in frames:
		var t := float(i) * dt

		# 1. Heel and forefoot physical contact force pulses.
		var force := 0.0
		if i < heel_imp_frames:
			force += sin(float(i) * heel_imp_inv)
		var i_toe := i - toe_frame
		if i_toe >= 0 and i_toe < toe_imp_frames:
			force += toe_force * sin(float(i_toe) * toe_imp_inv)

		# 2. Broadband contact noise & scuff noise (stereo-decorrelated).
		var n_a := rng.randf_range(-1.0, 1.0)
		var n_b := rng.randf_range(-1.0, 1.0)
		tr_lp_st += trans_lp * (n_a - tr_lp_st)
		tr_hp_st += trans_hp * (tr_lp_st - tr_hp_st)
		var trans_noise := tr_lp_st - tr_hp_st

		sc_lp_l += scuff_lp * (n_a - sc_lp_l)
		sc_hp_l += scuff_hp * (sc_lp_l - sc_hp_l)
		var scuff_l := sc_lp_l - sc_hp_l

		sc_lp_r += scuff_lp * (n_b - sc_lp_r)
		sc_hp_r += scuff_hp * (sc_lp_r - sc_hp_r)
		var scuff_r := sc_lp_r - sc_hp_r

		# 3. Excite floor modal resonators with contact force + subtle micro-grit.
		var excite := force * (1.0 + 0.35 * trans_noise)
		var m_out0 := b0_0 * excite + a1_0 * y0_1 + a2_0 * y0_2
		y0_2 = y0_1
		y0_1 = m_out0
		var m_out1 := b0_1 * excite + a1_1 * y1_1 + a2_1 * y1_2
		y1_2 = y1_1
		y1_1 = m_out1
		var m_out2 := b0_2 * excite + a1_2 * y2_1 + a2_2 * y2_2
		y2_2 = y2_1
		y2_1 = m_out2
		var modes_sum := g0 * m_out0 + g1 * m_out1 + g2 * m_out2

		# 4. Pitch-swept heavily damped structural body thud (heel + softer forefoot).
		body_phase += (body_f1 + body_df * e_body_sweep) * tau_dt
		var heel_body_env := e_body * (smoothstep(0.0, body_attack, t) if t < body_attack else 1.0)
		var body_sum := body_gain * heel_body_env * sin(body_phase)

		# 5. Heel & toe broadband contact transient + scuff envelopes.
		var trans_env := e_trans * (smoothstep(0.0, trans_attack, t) if t < trans_attack else 1.0)
		var scuff_env := scuff_gain * e_scuff * (smoothstep(0.0, 0.004, t) if t < 0.004 else 1.0)

		if i_toe >= 0:
			var t_toe := float(i_toe) * dt
			toe_phase += (toe_f1 + toe_df * e_toe_sweep) * tau_dt
			var toe_body_env := e_toe_body * (smoothstep(0.0, toe_body_attack, t_toe) if t_toe < toe_body_attack else 1.0)
			body_sum += toe_body_gain * toe_body_env * sin(toe_phase)
			trans_env += 0.38 * e_toe_trans * (smoothstep(0.0, toe_trans_attack, t_toe) if t_toe < toe_trans_attack else 1.0)
			scuff_env += toe_scuff_gain * e_toe_scuff * (smoothstep(0.0, 0.008, t_toe) if t_toe < 0.008 else 1.0)
			e_toe_sweep *= body_sweep_mul
			e_toe_body *= toe_body_decay_mul
			e_toe_trans *= toe_trans_decay_mul
			e_toe_scuff *= toe_scuff_decay_mul

		e_body_sweep *= body_sweep_mul
		e_body *= body_decay_mul
		e_trans *= trans_decay_mul
		e_scuff *= scuff_decay_mul

		var mono_core := body_sum + modes_sum + trans_gain * trans_env * trans_noise
		var dry_now := mono_core + 0.5 * scuff_env * (scuff_l + scuff_r)
		dry[i] = dry_now

		# 6. Short early room reflection taps (L/R decorrelated).
		var tap1 := dry[i - d1] if i >= d1 else 0.0
		var tap2 := dry[i - d2] if i >= d2 else 0.0
		var tap3 := dry[i - d3] if i >= d3 else 0.0
		var wet_in_l := tap1 * 0.62 + tap2 * 0.22 + tap3 * 0.34
		var wet_in_r := tap1 * 0.22 + tap2 * 0.60 + tap3 * 0.34
		rf_lp_l += refl_lp * (wet_in_l - rf_lp_l)
		rf_lp_r += refl_lp * (wet_in_r - rf_lp_r)

		var out_l := mono_core * gain_l + scuff_env * scuff_l * gain_l + refl_gain * rf_lp_l
		var out_r := mono_core * gain_r + scuff_env * scuff_r * gain_r + refl_gain * rf_lp_r

		if i >= fade_start:
			var tail := float(frames - 1 - i) / float(maxi(1, frames - fade_start))
			out_l *= tail
			out_r *= tail

		stereo[i * 2] = out_l
		stereo[i * 2 + 1] = out_r
		var abs_now := maxf(absf(out_l), absf(out_r))
		if abs_now > max_abs:
			max_abs = abs_now

	var norm := spec.target_peak / max_abs
	var pcm := PackedByteArray()
	pcm.resize(frames * 4)
	for i in frames:
		var sl := clampf(stereo[i * 2] * norm, -0.95, 0.95)
		var sr := clampf(stereo[i * 2 + 1] * norm, -0.95, 0.95)
		pcm.encode_s16(i * 4, roundi(sl * 32767.0))
		pcm.encode_s16(i * 4 + 2, roundi(sr * 32767.0))

	var clip := AudioStreamWAV.new()
	clip.format = AudioStreamWAV.FORMAT_16_BITS
	clip.stereo = true
	clip.mix_rate = RATE
	clip.data = pcm
	return clip
