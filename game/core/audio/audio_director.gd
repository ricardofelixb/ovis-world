extends Node3D

signal cue_played(stem: String, caption: String)

const SessionState = preload("res://core/session.gd")
const Board = preload("res://core/presentation/operations_board.gd")
const Cast = preload("res://characters/cast/cast.gd")
const Contract = preload("res://core/world_contract.gd")
const SOUND_LAYER := 1 << 16
const Weather = preload("res://worlds/meridian/weather.gd")
const TimeOfDay = preload("res://worlds/meridian/time_of_day.gd")
const STEMS := "res://core/audio/stems/"

# Agent key -> current-floor desk, or null for caption-only events.
# Without a resolver, all agents share the mounted desk.
var desk_for_agent: Callable
var _weather: Weather
var _clock: TimeOfDay
var _rain: AudioStreamPlayer3D
var _city: AudioStreamPlayer3D
var _train: AudioStreamPlayer3D
var _thunder: AudioStreamPlayer3D
var _train_in := randf_range(540, 840)
var _desk: Vector3
var _session: SessionState
var _caption: Callable
var _previous: Dictionary
var _bell_after := {}
var _celebrated := {}
var _flips := 0
var _voices := {}
var _keys := preload("pane_foley.gd").new()


# Godot releases stopped voices on a later mix, which may never run at shutdown.
# A movie still records audio with the Dummy driver.
static func has_output() -> bool:
	return DisplayServer.get_name() != "headless" or AudioServer.get_driver_name() != "Dummy" \
		or not Engine.get_write_movie_path().is_empty()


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
		if has_output():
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
	_desk = Contract.find_anchor(room, "desk_slot_*").global_position + Vector3.UP
	_weather = weather
	_clock = clock
	_zone(Contract.find_anchor(room, "sound_zone_lobby"), Vector3(4, 4, 6), 0.26)
	_zone(Contract.find_anchor(room, "sound_zone_board"), Vector3(22, 4, 6), 0.12)
	_zone(Contract.find_anchor(room, "sound_zone_niche"), Vector3(4, 4, 6), 0.19)
	_source("room_hvac", &"Ambience", Vector3(2, 3, 0), -1, true)
	var rack := Contract.find_anchor(room, "rack").global_position + Vector3.UP
	_source("server_fans", &"Ambience", rack, -9, true).area_mask = SOUND_LAYER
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
	if not _weather.reduce_flashes and has_output():
		_thunder.play()


func _process(delta: float) -> void:
	_rain.volume_linear = _weather.rain * 0.82
	_city.volume_db = lerpf(-9, -2, _clock.daylight)
	if _weather.reduce_flashes and _thunder.playing:
		_thunder.stop()
	_train_in -= delta
	if _train_in <= 0:
		if has_output():
			_train.play()
		_train_in = randf_range(540, 840)


func bind_events(session: SessionState, board: Node3D, caption: Callable) -> void:
	_session = session
	_caption = caption
	_pool("lift_chime", &"Cues", Vector3(0, 1.7, 5.48), 0)
	_pool("split_flap", &"Foley", board.global_position, -9, 6)
	_pool("attention_bell", &"Cues", _desk, 0, 3)
	_pool("completion_chirp", &"Cues", _desk, 0, 3)
	for i in range(1, 5):
		_pool("key_%d" % i, &"Foley", _desk, -21)
	_previous = session.mirror.agents.duplicate()
	board.connect("flipped", func() -> void: _flips += 1)
	session.link.received.connect(on_model_patch)
	session.link.state_changed.connect(_keys.clear)
	session.focus_changed.connect(_keys.clear.unbind(1))


# Each player has one voice. Separate players let simultaneous row changes
# start in the same physics tick without overwriting a pending play().
func _pool(stem: String, bus: StringName, point: Vector3, db: float, count := 1) -> void:
	var player := _source(stem, bus, point, db)
	player.area_mask = SOUND_LAYER
	var pool := [player]
	for i in count - 1:
		var copy := player.duplicate() as AudioStreamPlayer3D
		add_child(copy)
		pool.append(copy)
	_voices[stem] = pool


func _current_desk(key: String) -> Node3D:
	if not desk_for_agent.is_valid():
		return null
	# A freed node cannot even be assigned to a typed Node3D variable.
	var result: Variant = desk_for_agent.call(key)
	if not is_instance_valid(result):
		return null
	var desk: Node3D = result
	return desk if desk.is_inside_tree() and not desk.is_queued_for_deletion() else null


func _play(stem: String, text := "", agent_key := "") -> void:
	var point := _desk
	if not agent_key.is_empty() and not desk_for_agent.is_null():
		var desk := _current_desk(agent_key)
		if not desk:
			if text:
				_caption.call(text)
			return
		point = desk.global_position + Vector3.UP
	var pool: Array = _voices[stem]
	var player: AudioStreamPlayer3D = pool.pop_front()
	pool.append(player)
	if not agent_key.is_empty():
		player.global_position = point
	if has_output():
		player.play()
	if text:
		_caption.call(text)
	cue_played.emit(stem, text)


func lift_opened() -> void:
	_play("lift_chime", "[Lift chime]")


# Link delivers accepted frames after Mirror and the visible board have updated.
func on_model_patch(patch: Dictionary) -> void:
	if not is_inside_tree():
		return
	var link := _session.link
	var live := link.state == SessionState.Link.State.READY and link.host_state == "connected" and not link.mirror.needs_snapshot
	var agents := link.mirror.agents
	if patch.type in ["world.patch", "world.snapshot"]:
		if live and patch.type == "world.patch":
			# Flips are anonymous. Never let helper rows or summaries add voices.
			var ops: Array = patch.ops
			for i in mini(_flips, _lead_flips(ops, agents)):
				_play("split_flap", "[board] updated")
			for op: Dictionary in patch.ops:
				if op.collection != "agents" or op.op != "put":
					continue
				var key: String = op.key
				if not _previous.has(key) or not agents.has(key):
					continue
				# Mirror holds the final state. Compare it only once per key.
				var before: Dictionary = _previous[key]
				_previous.erase(key)
				var current: Dictionary = agents[key]
				_transition(key, before, current)
		_flips = 0
		_previous = agents.duplicate()
	if not live:
		_keys.clear()
	elif str(patch.type).begins_with("desk.terminal."):
		_terminal(patch)


func _lead_flips(ops: Array, agents: Dictionary) -> int:
	if not _flips:
		return 0
	var changed := {}
	for op: Dictionary in ops:
		if op.collection != "agents" or changed.has(op.key):
			continue
		var before: Dictionary = _previous.get(op.key, {})
		var current: Dictionary = agents.get(op.key, {})
		if not _lead(before) or not _lead(current):
			continue
		if Board.agent_label(before) != Board.agent_label(current):
			changed[op.key] = true
		for field: String in ["attention", "needsYou", "pendingPrompt", "workspaceLabel", "machineId"]:
			if before.get(field) != current.get(field):
				changed[op.key] = true
				break
	return changed.size()


static func _lead(agent: Dictionary) -> bool:
	return not agent.is_empty() and not Board._helper(agent) and agent.get("freshness", "live") == "live"


func _terminal(frame: Dictionary) -> void:
	var key := _session.focused_agent_key
	# Session has already followed a handoff by the time we see the status.
	if key.is_empty() or key != _session.desk_agent_key or frame.get("next_agent_key", frame.agent_key) != key:
		return
	var agent: Dictionary = _session.mirror.agents.get(key, {})
	var working: bool = agent.get("attention") == "working" and not agent.get("needsYou", false)
	if _lead(agent) and _keys.stroke(frame) and working:
		_play("key_%d" % randi_range(1, 4), "", key)


func _transition(key: String, before: Dictionary, agent: Dictionary) -> void:
	if not _lead(before) or not _lead(agent):
		return
	var species := StringName(str(agent.get("species", "sheep")))
	var who := String(species).capitalize() if species in Cast.EYE_DEPTH else "Sheep"
	if agent.get("needsYou", false):
		var now := Time.get_ticks_msec()
		if not before.get("needsYou", false) and now >= _bell_after.get(key, 0):
			_bell_after[key] = now + 60000
			_play("attention_bell", "[bell] %s needs you" % who, key)
	elif agent.get("attention") == "done" and not agent.get("finishSeen", false):
		var finish: Variant = agent.get("finish")
		if finish and _celebrated.get(key) == finish:
			return
		if finish:
			_celebrated[key] = finish
		if before.get("attention") != "done" or (finish and finish != before.get("finish")):
			_play("completion_chirp", "[chirp] %s finished" % who, key)
