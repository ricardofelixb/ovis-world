extends "res://tests/case.gd"

const Footsteps = preload("res://core/audio/footsteps.gd")


static func _stats(stream: AudioStreamWAV) -> Dictionary[String, float]:
	var data := stream.data
	var frames := data.size() / 4
	var peak := 0.0
	var peak_early := 0.0
	var early_frames := mini(frames, roundi(stream.mix_rate * 0.010))
	var sum_l := 0.0
	var sum_r := 0.0
	var sum_diff := 0.0
	var sum_sq := 0.0
	var prev_mono := 0.0
	var lr_diff := 0.0
	for i in frames:
		var l := float(data.decode_s16(i * 4)) / 32768.0
		var r := float(data.decode_s16(i * 4 + 2)) / 32768.0
		var m := 0.5 * (l + r)
		var a := maxf(absf(l), absf(r))
		if a > peak:
			peak = a
		if i < early_frames and a > peak_early:
			peak_early = a
		sum_l += l * l
		sum_r += r * r
		sum_sq += m * m
		lr_diff += absf(l - r)
		if i > 0:
			var d := m - prev_mono
			sum_diff += d * d
		prev_mono = m
	var inv := 1.0 / maxf(1.0, float(frames))
	var rms := sqrt(sum_sq * inv)
	var hf_ratio := sqrt(sum_diff * inv) / maxf(rms, 0.00001)
	var out: Dictionary[String, float] = {
		"frames": float(frames),
		"peak": peak,
		"early_ratio": peak_early / maxf(peak, 0.00001),
		"rms": rms,
		"rms_l": sqrt(sum_l * inv),
		"rms_r": sqrt(sum_r * inv),
		"lr_diff": lr_diff * inv,
		"hf_ratio": hf_ratio,
	}
	return out


func test_surfaces_generate_valid_distinct_stereo_banks() -> void:
	var footsteps := Footsteps.new()
	check(not footsteps.has_surface("glass"), "unknown surface reports false")
	var hf_by_surface: Dictionary[String, float] = {}
	var early_by_surface: Dictionary[String, float] = {}
	for surface: String in ["oak", "travertine", "rug"]:
		check(footsteps.has_surface(surface), "missing surface " + surface)
		var walk_bank := footsteps.bank(surface, Footsteps.GAIT_WALK)
		var sprint_bank := footsteps.bank(surface, Footsteps.GAIT_SPRINT)
		check(walk_bank.size() >= 4, surface + " needs multiple walk variations")
		check(sprint_bank.size() >= 4, surface + " needs multiple sprint variations")
		var hf_sum := 0.0
		var early_sum := 0.0
		var walk_len := 0.0
		var sprint_len := 0.0
		for gait_idx in 2:
			var bank: Array[AudioStreamWAV] = walk_bank if gait_idx == 0 else sprint_bank
			var seen_hashes: Dictionary[int, bool] = {}
			var left_biased := 0
			var right_biased := 0
			for stream: AudioStreamWAV in bank:
				check(stream.format == AudioStreamWAV.FORMAT_16_BITS, "16-bit WAV")
				check(stream.stereo, "stereo WAV")
				check(stream.mix_rate >= 32000, "high sample rate")
				check(stream.data.size() > 0 and stream.data.size() % 4 == 0, "valid stereo PCM")
				var st := _stats(stream)
				check(st["peak"] > 0.15 and st["peak"] < 0.98, surface + " non-silent non-clipping")
				check(st["rms"] > 0.015, surface + " audible RMS")
				check(st["lr_diff"] > 0.001, surface + " genuine stereo image")
				var digest := hash(stream.data)
				check(not seen_hashes.has(digest), surface + " variations must be distinct")
				seen_hashes[digest] = true
				if st["rms_l"] > st["rms_r"]:
					left_biased += 1
				elif st["rms_r"] > st["rms_l"]:
					right_biased += 1
				if gait_idx == 0:
					hf_sum += st["hf_ratio"]
					early_sum += st["early_ratio"]
					walk_len += st["frames"]
				else:
					sprint_len += st["frames"]
			check(left_biased > 0 and right_biased > 0, surface + " bank has both left and right stereo bias")
		check(sprint_len < walk_len, surface + " sprint clips are tighter than walk clips")
		hf_by_surface[surface] = hf_sum / float(walk_bank.size())
		early_by_surface[surface] = early_sum / float(walk_bank.size())
	check(hf_by_surface["travertine"] > hf_by_surface["oak"] and hf_by_surface["oak"] > hf_by_surface["rug"],
		"travertine brighter than oak, oak brighter than rug")
	check(early_by_surface["rug"] < early_by_surface["travertine"],
		"rug has softer initial attack than travertine")
	footsteps.free()


func test_steps_alternate_feet_and_never_repeat_back_to_back() -> void:
	var footsteps := Footsteps.new()
	var voices := footsteps.voices()
	check(voices.size() >= 3, "dedicated voice pool")
	for voice: AudioStreamPlayer in voices:
		check(voice.bus == &"Foley", "footstep voice uses Foley bus")
	var used_voices: Dictionary[AudioStreamPlayer, bool] = {}
	var prev_foot := -1
	var prev_stream: AudioStreamWAV = null
	var prev_by_foot: Dictionary[int, AudioStreamWAV] = {}
	for i in 24:
		var voice := footsteps.play("oak", Footsteps.WALK_INTENSITY)
		check(voice != null and voice in voices, "returns pooled voice")
		used_voices[voice] = true
		if prev_foot >= 0:
			check(footsteps.last_foot != prev_foot, "steps alternate left and right")
		check(footsteps.last_stream != null and footsteps.last_stream != prev_stream,
			"consecutive steps never repeat the exact same variation")
		if prev_by_foot.has(footsteps.last_foot):
			check(footsteps.last_stream != prev_by_foot[footsteps.last_foot],
				"same foot does not repeat back-to-back")
		prev_foot = footsteps.last_foot
		prev_stream = footsteps.last_stream
		prev_by_foot[footsteps.last_foot] = footsteps.last_stream
	check(used_voices.size() == voices.size(), "rotates across all pooled voices")
	footsteps.free()


func test_intensity_scales_gait_volume_and_pitch_dynamically() -> void:
	var footsteps := Footsteps.new()
	var soft_db := 0.0
	var walk_db := 0.0
	var sprint_db := 0.0
	var soft_pitch := 0.0
	var walk_pitch := 0.0
	var sprint_pitch := 0.0
	var walk_pitches: Dictionary[int, bool] = {}
	var walk_dbs: Dictionary[int, bool] = {}
	const SAMPLES := 16
	for i in SAMPLES:
		footsteps.play("travertine", 0.25)
		check(footsteps.last_gait == Footsteps.GAIT_WALK, "ease uses walk bank")
		soft_db += footsteps.last_volume_db
		soft_pitch += footsteps.last_pitch_scale
		footsteps.play("travertine", Footsteps.WALK_INTENSITY)
		check(footsteps.last_gait == Footsteps.GAIT_WALK, "walk uses walk bank")
		walk_db += footsteps.last_volume_db
		walk_pitch += footsteps.last_pitch_scale
		walk_pitches[roundi(footsteps.last_pitch_scale * 10000.0)] = true
		walk_dbs[roundi(footsteps.last_volume_db * 1000.0)] = true
		footsteps.play("travertine", 1.0)
		check(footsteps.last_gait == Footsteps.GAIT_SPRINT, "sprint uses sprint bank")
		sprint_db += footsteps.last_volume_db
		sprint_pitch += footsteps.last_pitch_scale
	soft_db /= float(SAMPLES)
	walk_db /= float(SAMPLES)
	sprint_db /= float(SAMPLES)
	soft_pitch /= float(SAMPLES)
	walk_pitch /= float(SAMPLES)
	sprint_pitch /= float(SAMPLES)
	check(soft_db < walk_db - 1.5, "soft steps quieter than steady walk")
	var sprint_boost := sprint_db - walk_db
	check(sprint_boost >= 6.0 and sprint_boost <= 8.5, "sprint louder by 6..8.5 dB over a quiet walk")
	check(soft_pitch < walk_pitch and walk_pitch < sprint_pitch, "pitch brightens with speed")
	check(walk_pitches.size() > 1 and walk_dbs.size() > 1, "organic per-step jitter")
	# Boundary intensities clamp safely and unknown surfaces fall back gracefully.
	footsteps.play("oak", -1.0)
	check(footsteps.last_gait == Footsteps.GAIT_WALK and footsteps.last_stream != null, "low clamp")
	footsteps.play("unknown_floor", 2.0)
	check(footsteps.last_gait == Footsteps.GAIT_SPRINT and footsteps.last_stream != null, "high clamp & fallback")
	footsteps.free()
