extends RefCounted

const AudioDirector = preload("res://core/audio/audio_director.gd")
const ReplyTurn = preload("res://characters/reply_turn.gd")
const Cast = preload("res://characters/cast/cast.gd")
const Board = preload("operations_board.gd")
const Habits = preload("desk_habits.gd")
const Vapour = preload("vapour.gd")
const Pendant = preload("res://worlds/shared/pendant.gd")
const SHEEP := "res://characters/sheep/animated_sheep.tscn"
const WARM := Color("ffdeb9")
const MINT := Color("89e6c4")
const AMBER := Color("ff9c37")
const CORAL := Color("ff8a5c")
const AMBIENT_SPILL := Color("a6d8e3")
const PENDANT_STEADY := 1.12
const PENDANT_FADE := 0.55
const FLAG_UP := 0.0
const FLAG_DOWN := -96.0
const FLAG_RAISE_DURATION := 0.36
const FLAG_LOWER_DURATION := 0.30
const FLAG_OFF_ALBEDO := Color("344549")
const FLAG_AUDIO_RATE := 22050

# Synthesize once at load so the first live status change only starts playback.
static var _flag_raise_wav := _flag_click_stream(true)
static var _flag_lower_wav := _flag_click_stream(false)

var pose: StringName
var raised := false
var finished := false
var steam := false # Working status for desk and audio cues, independent of the mug.
var intensity := 0.0
var actor: Node3D
var _input: Resource
var _desk: Node3D
var _pulse: Tween
var _pendant: Pendant
var _pendant_pulse: Tween
var _pendant_still := false
var _vapour: Vapour
var _spill: OmniLight3D
var _species: StringName
var _last := {}
var _animate := false
var _burst := 0.0
var _remaining := 0.0
var _celebrated := {}
var _habits := Habits.new()
var _worked_s := 0.0
var _was_working := false
var _inactive := true
var _reduced := false
var _focused := false
var _spill_phase := 0.0
var _measured_color := Color.BLACK
var _flag_from := FLAG_DOWN
var _flag_target := FLAG_DOWN
var _flag_elapsed := 0.0
var _flag_duration := 0.0
var _flag_pulse_phase := 0.0
var _flag_signal: StandardMaterial3D
var _flag_signal_energy := 0.0
var _flag_signal_pulse := false
var _flag_sound: AudioStreamPlayer3D
var _flag_flips := 0


func mount(desk: Node3D, pendant: Pendant = null) -> void:
	_desk = desk
	_pendant = pendant
	_spill = OmniLight3D.new()
	_vapour = Vapour.new()
	_vapour.position.y = 0.1
	var mug := desk.get_node("mug") as Node3D
	if not mug.has_meta(&"coaster"):
		mug.set_meta(&"coaster", mug.transform)
	for node in mug.find_children("*", "MeshInstance3D", true, false):
		(node as MeshInstance3D).layers = 2
	mug.add_child(_vapour)
	_spill.position = Vector3(0.14, -0.04, -0.08)
	_spill.omni_range = 1.45
	_spill.omni_attenuation = 1.35
	_spill.light_specular = 0.28
	_spill.light_bake_mode = Light3D.BAKE_DISABLED
	_spill.light_cull_mask = 3
	_spill.shadow_enabled = false
	_spill.distance_fade_enabled = true
	_spill.distance_fade_begin = 11.0
	_spill.distance_fade_length = 4.0
	_spill.visible = false
	desk.get_node("monitor_surface").add_child(_spill)
	_bind_flag(desk)


func apply(agent: Dictionary, stale: bool, reduced: bool) -> void:
	var status := str(agent.get("attention", "unknown"))
	var inactive: bool = stale or agent.get("freshness", "live") != "live"
	var was_raised := raised
	var was_finished := finished
	var was_inactive := _inactive
	var approval: bool = agent.get("pendingPrompt", false) == true or status == "approval"
	raised = not inactive and (agent.get("needsYou", false) or approval)
	finished = not inactive and not raised and not Board._helper(agent) \
		and status == "done" and not agent.get("finishSeen", false)
	steam = not inactive and not raised and status == "working"
	if inactive or raised:
		pose = &"unknown" if inactive else &"blocked"
	elif status == "done":
		pose = _finish_pose(agent)
	else:
		pose = StringName(status)
	var replaced: bool = agent.get("key") != _last.get("key")
	_inactive = inactive or agent.is_empty()
	_reduced = reduced
	if replaced:
		_habits.configure(str(agent.get("key", "")))
		_spill_phase = float(absi(str(agent.get("key", "")).hash()) % 997) * 0.017
		_worked_s = 0.0
		_was_working = false
		_restore_mug()
	elif _was_working and not steam and not _inactive and not raised and pose in [&"idle", &"done-unseen"]:
		_habits.note_finish(_worked_s)
		_worked_s = 0.0
	_was_working = steam
	if _inactive or raised or reduced:
		_habits.cancel()
		_restore_mug()
	elif _habits.active != &"" and _habits.weight_for(_habits.active, _habit_state(), 12.0, false) <= 0.0:
		_habits.cancel()
		_restore_mug()
	_animate = steam and not reduced
	if not _animate or replaced:
		_burst = 0.0
		_remaining = 0.0
	if not steam or replaced:
		output(0, Color.BLACK)
	var first := _last.is_empty() and not agent.is_empty()
	_last = agent
	if not _desk:
		return
	_vapour.visible = not reduced
	# The brass arm rests horizontally about the authored pivot.
	_update_flag(was_raised or was_finished, raised or finished, approval, reduced, replaced, first, was_inactive)
	var bulb := _desk.get_node("lamp/Bulb") as SpotLight3D
	var next_color := AMBER if raised else MINT if finished else WARM
	var hold_raised := raised and was_raised
	var hold_finished := finished and was_finished
	if (not hold_raised and not hold_finished) or reduced:
		if _pulse:
			_pulse.kill()
		var next_energy := 0.3 if inactive else 4.5 if raised else 3.8 if finished else 1.4
		if (raised or finished) and not reduced:
			bulb.light_color = next_color
			bulb.light_energy = next_energy
			_pulse = bulb.create_tween()
			_pulse.tween_property(bulb, "light_energy", 7.0 if raised else 5.4, 0.18)
			_pulse.tween_property(bulb, "light_energy", next_energy, 0.45)
		elif (was_raised or was_finished) and not (reduced or replaced or first or inactive):
			_pulse = bulb.create_tween().set_parallel(true).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
			_pulse.tween_property(bulb, "light_color", next_color, 0.35)
			_pulse.tween_property(bulb, "light_energy", next_energy, 0.35)
		else:
			bulb.light_color = next_color
			bulb.light_energy = next_energy
	var waiting := not inactive and status == "waiting"
	_update_pendant(approval, raised or waiting, reduced, replaced or first)
	_mascot(agent, inactive, reduced, replaced)
	_pose_hands()
	_update_spill()


func _update_pendant(approval: bool, breathe: bool, reduced: bool, replaced: bool) -> void:
	if not _pendant:
		return
	var tone := Color.TRANSPARENT
	if breathe:
		tone = CORAL if approval else AMBER
	elif finished:
		tone = MINT
	elif steam:
		tone = WARM
	var changed := tone != _pendant.tone or replaced
	if not changed and reduced == _pendant_still:
		return
	_pendant_still = reduced
	if _pendant_pulse:
		_pendant_pulse.kill()
		_pendant_pulse = null
	# A finish pops straight to mint, then settles with its own accent.
	var fade := PENDANT_FADE if changed and not (finished or reduced or replaced or _inactive) else 0.0
	if tone == Color.TRANSPARENT:
		_pendant.release(fade)
		return
	var accent := finished and changed and not reduced
	_pendant.show_status(tone, 1.40 if accent else PENDANT_STEADY, fade)
	if not reduced and breathe:
		_pendant_pulse = _pendant.create_tween().set_loops().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		_pendant_pulse.tween_property(_pendant, "level", 0.92, 1.7)
		_pendant_pulse.tween_property(_pendant, "level", PENDANT_STEADY, 1.7)
	elif accent:
		_pendant_pulse = _pendant.create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		_pendant_pulse.tween_property(_pendant, "level", PENDANT_STEADY, 0.65)


# Keep the DONE inscription on reconnect, but don't restart a one-shot action.
func _finish_pose(agent: Dictionary) -> StringName:
	if not agent.get("finish"):
		return &"done-unseen"
	var finish: Dictionary = agent.finish
	var key := str(agent.key)
	if _celebrated.get(key) == finish:
		return pose if _last.get("key") == key and pose == &"done-unseen" else &"idle"
	_celebrated[key] = finish.duplicate()
	return &"done-unseen"


func _mascot(agent: Dictionary, inactive: bool, reduced: bool, replaced: bool) -> void:
	if agent.is_empty():
		if actor:
			actor.free()
		actor = null
		_input = null
		_species = &""
		return
	var species := StringName(str(agent.get("species", "sheep")))
	if species not in Cast.EYE_DEPTH:
		species = &"sheep"
	if _species != species:
		_habits.cancel()
		_restore_mug()
		_species = species
		if actor:
			actor.free()
		_input = null
		var path := SHEEP if species == &"sheep" else "res://characters/cast/cast.tscn"
		if not ResourceLoader.exists(path):
			return
		actor = (load(path) as PackedScene).instantiate() as Node3D
		if actor is Cast:
			var cast_actor := actor as Cast
			cast_actor.set_species(species)
			cast_actor.species_changed.connect(_on_species_changed)
		else:
			_input = actor.get("input")
		_desk.get_node("seat_mascot").add_child(actor)
	if actor is Cast:
		var cast := actor as Cast
		cast.set_reduced_motion(reduced or inactive)
		var mood := StringName(str(agent.get("mood", "content")))
		if inactive or pose == &"idle":
			mood = &"content"
		elif steam:
			mood = &"stab"
		cast.set_mood(mood)
		if _habits.active == &"" and (replaced or _habit_state() != &"idle"):
			cast.set_habit(&"", 0.0, 0.0)
	elif _input:
		_input.set("state", pose)
	if actor and actor.get_meta(&"dim", false) != inactive:
		actor.set_meta(&"dim", inactive)
		for mesh: MeshInstance3D in actor.find_children("*", "MeshInstance3D", true, false):
			mesh.transparency = 0.45 if inactive else 0.0


func species() -> StringName:
	return _species


func gaze(eye: Vector3, distance: float) -> void:
	if actor is Cast:
		(actor as Cast).set_attention(actor.to_local(eye))
	elif _input:
		_input.set("user_position", eye)
		_input.set("user_distance", distance)


func set_focused(focused: bool) -> void:
	if _focused == focused:
		return
	_focused = focused
	_update_spill()


func output(value: float, color: Color) -> void:
	intensity = value
	_measured_color = color
	if value > 0.0 and actor is Cast:
		_habits.cancel()
		(actor as Cast).set_habit(&"", 0.0, 0.0)
	if _desk:
		_update_spill()
		_pose_hands()


func hands_off_keys() -> bool:
	if not actor:
		return false
	var reply: ReplyTurn = actor.get(&"reply")
	return actor.get(&"gait") != null or (reply and reply.engaged) or (actor.has_method(&"is_listening") and actor.call(&"is_listening"))


func is_typing_burst() -> bool:
	if hands_off_keys():
		return false
	return _animate and _burst > 0.0 and intensity <= 0.0 and _habits.active == &""


func _update_spill() -> void:
	if not is_instance_valid(_spill):
		return
	if intensity > 0.0:
		_spill.visible = true
		_spill.light_color = _measured_color
		_spill.light_energy = lerpf(0.35, 1.05, clampf(intensity, 0.0, 1.0))
	elif steam and not _focused:
		_spill.visible = true
		_spill.light_color = AMBIENT_SPILL
		if _reduced:
			_spill.light_energy = 0.20
		elif _burst > 0.0 and _habits.active == &"":
			var ripple := 0.65 + 0.35 * sin(_spill_phase * 5.7) * cos(_spill_phase * 2.3)
			_spill.light_energy = 0.24 + 0.14 * _burst * ripple
		else:
			_spill.light_energy = 0.14 + 0.025 * sin(_spill_phase * 1.4)
	else:
		_spill.visible = false
		_spill.light_energy = 0.0


func trigger_habit(habit: StringName, look_side := 1) -> void:
	if _inactive or _reduced or raised or not (actor is Cast):
		return
	_habits.force_habit(habit, look_side)
	(actor as Cast).set_habit(_habits.active, _habits.elapsed, _habits.duration, _habits.side)


func _on_species_changed(species: StringName) -> void:
	_species = species
	_habits.cancel()
	_restore_mug()


func _restore_mug() -> void:
	if not is_instance_valid(_desk) or not _desk.has_node("mug"):
		return
	var mug := _desk.get_node("mug") as Node3D
	if mug.has_meta(&"coaster"):
		var home: Transform3D = mug.get_meta(&"coaster")
		if not mug.transform.is_equal_approx(home):
			mug.transform = home


static func _system_hour() -> float:
	var local := Time.get_time_dict_from_system()
	var seconds: float = local.hour * 3600 + local.minute * 60 + local.second
	return seconds / 3600.0


func _habit_state() -> StringName:
	if steam:
		return &"working"
	if pose == &"idle":
		return &"idle"
	if pose == &"done-unseen" and actor is Cast and not (actor as Cast).is_celebrating():
		return &"idle"
	return pose


# Local acting only. Neither a watch nor output is needed to read and type.
func advance(delta: float, hour := -1.0) -> void:
	_advance_flag(delta)
	if _animate:
		_worked_s += delta
		_spill_phase += delta
	if actor is Cast and not _inactive and not _reduced:
		var cast := actor as Cast
		var clock_hour := hour if hour >= 0.0 else _system_hour()
		# Start working sips only between local typing bursts; measured output
		# still interrupts any active habit immediately.
		var defer_start := steam and _burst > 0.0
		var was_active := _habits.active != &""
		var completed := _habits.advance(delta, _habit_state(), clock_hour, cast.is_speaking(), intensity > 0.0, defer_start)
		if completed:
			cast.finish_habit()
		elif was_active or _habits.active != &"":
			cast.set_habit(_habits.active, _habits.elapsed, _habits.duration, _habits.side)
	if not _animate:
		_update_spill()
		return
	if _habits.active != &"" and intensity <= 0.0:
		if _burst > 0.0:
			_burst = 0.0
			_pose_hands()
		_update_spill()
		return
	_remaining -= delta
	if _remaining <= 0:
		_pose_hands()
	_update_spill()


func _pose_hands() -> void:
	if _animate and _remaining <= 0:
		if _burst > 0:
			_burst = 0.0
			_remaining = randf_range(.65, 1.85)
		else:
			_burst = randf_range(.38, .88)
			_remaining = randf_range(1.3, 3.6)
	var drive := intensity if intensity > 0 and _animate else _burst
	if actor is Cast:
		(actor as Cast).set_typing(drive)
	elif _input:
		_input.set("intensity", drive)


func _bind_flag(desk: Node3D) -> void:
	for node in desk.find_children("SM_Pennant*", "MeshInstance3D", true, false):
		var piece := node as MeshInstance3D
		if not piece.mesh:
			continue
		for i in piece.mesh.get_surface_count():
			var base := piece.mesh.surface_get_material(i) as StandardMaterial3D
			if base and base.resource_name == "Signal":
				if not _flag_signal:
					_flag_signal = base.duplicate() as StandardMaterial3D
					_flag_signal.resource_local_to_scene = true
					_flag_signal.emission_enabled = true
					_flag_signal.albedo_color = FLAG_OFF_ALBEDO
					_flag_signal.emission = Color.BLACK
					_flag_signal.emission_energy_multiplier = 0.0
				piece.set_surface_override_material(i, _flag_signal)
	var flag := desk.get_node_or_null("flag") as Node3D
	if not flag:
		return
	_flag_sound = AudioStreamPlayer3D.new()
	_flag_sound.name = "FlagClick"
	_flag_sound.bus = &"Foley"
	_flag_sound.volume_db = -12.0
	_flag_sound.unit_size = 2.5
	_flag_sound.max_distance = 14.0
	_flag_sound.area_mask = AudioDirector.SOUND_LAYER
	flag.add_child(_flag_sound)


func _update_flag(was_up: bool, up: bool, approval: bool, reduced: bool, replaced: bool, first: bool, was_inactive: bool) -> void:
	var flag := _desk.get_node("flag") as Node3D
	var target_z := FLAG_UP if up else FLAG_DOWN
	var instant := reduced or replaced or first or was_inactive or _inactive or not flag.has_meta(&"raised")
	flag.set_meta(&"raised", up)
	if instant:
		_flag_duration = 0.0
		_flag_elapsed = 0.0
		_flag_from = target_z
		_flag_target = target_z
		flag.set_meta(&"flag_animating", false)
		if not is_equal_approx(flag.rotation_degrees.z, target_z):
			flag.rotation_degrees.z = target_z
	elif up != was_up:
		_flag_from = flag.rotation_degrees.z
		_flag_target = target_z
		_flag_elapsed = 0.0
		_flag_duration = FLAG_RAISE_DURATION if up else FLAG_LOWER_DURATION
		flag.set_meta(&"flag_animating", true)
		_play_flag_click(up)
	if not _flag_signal:
		return
	if raised:
		var tint := CORAL if approval else AMBER
		_flag_signal.albedo_color = tint
		_flag_signal.emission = tint
		_flag_signal_energy = 2.0 if approval else 1.8
		_flag_signal_pulse = not reduced
		if not _flag_signal_pulse:
			_flag_signal.emission_energy_multiplier = _flag_signal_energy
		elif not was_up:
			_flag_pulse_phase = 0.0
			_flag_signal.emission_energy_multiplier = _flag_signal_energy
	elif finished:
		_flag_signal.albedo_color = MINT
		_flag_signal.emission = MINT
		_flag_signal_energy = 1.5
		_flag_signal_pulse = false
		_flag_signal.emission_energy_multiplier = _flag_signal_energy
	else:
		_flag_signal.albedo_color = FLAG_OFF_ALBEDO
		_flag_signal.emission = Color.BLACK
		_flag_signal_energy = 0.0
		_flag_signal_pulse = false
		_flag_signal.emission_energy_multiplier = 0.0


func _advance_flag(delta: float) -> void:
	if delta <= 0.0 or not is_instance_valid(_desk):
		return
	if _flag_duration > 0.0:
		var flag := _desk.get_node_or_null("flag") as Node3D
		if flag:
			_flag_elapsed += delta
			if _flag_elapsed >= _flag_duration:
				flag.rotation_degrees.z = _flag_target
				_flag_duration = 0.0
				flag.set_meta(&"flag_animating", false)
			else:
				var u := clampf(_flag_elapsed / _flag_duration, 0.0, 1.0)
				if _flag_target > _flag_from:
					# Underdamped spring overshoot past vertical, landing at exact 1.0 when u == 1.0.
					var spring := 1.0 - exp(-5.5 * u) * cos(u * 2.5 * PI)
					flag.rotation_degrees.z = lerpf(_flag_from, _flag_target, spring)
				elif u <= 0.6:
					var t := u / 0.6
					flag.rotation_degrees.z = lerpf(_flag_from, _flag_target, t * t)
				else:
					var b := (u - 0.6) / 0.4
					flag.rotation_degrees.z = _flag_target + 6.5 * sin(b * PI) * (1.0 - 0.35 * b)
	if _flag_signal and _flag_signal_pulse:
		_flag_pulse_phase += delta
		_flag_signal.emission_energy_multiplier = _flag_signal_energy * (0.82 + 0.18 * sin(_flag_pulse_phase * 2.6))


func _play_flag_click(up: bool) -> void:
	if not is_instance_valid(_flag_sound):
		return
	_flag_flips += 1
	_flag_sound.stream = _flag_raise_wav if up else _flag_lower_wav
	if AudioDirector.has_output() and _flag_sound.is_inside_tree():
		_flag_sound.play()


static func _flag_click_stream(up: bool) -> AudioStreamWAV:
	var duration := 0.085 if up else 0.070
	var primary := 1560.0 if up else 1040.0
	var overtone := 3140.0 if up else 2090.0
	var decay := 34.0 if up else 44.0
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = FLAG_AUDIO_RATE
	var samples := roundi(FLAG_AUDIO_RATE * duration)
	var bytes := PackedByteArray()
	bytes.resize(samples * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 97 if up else 131
	for i in samples:
		var t := float(i) / FLAG_AUDIO_RATE
		var attack := smoothstep(0.0, 0.002, t)
		var ring := (0.62 * sin(TAU * primary * t) + 0.28 * sin(TAU * overtone * t)) * exp(-decay * t)
		var latch := rng.randf_range(-1.0, 1.0) * 0.45 * exp(-260.0 * t)
		var sample := clampf(attack * (ring + latch), -1.0, 1.0)
		bytes.encode_s16(i * 2, roundi(26000.0 * sample))
	stream.data = bytes
	return stream
