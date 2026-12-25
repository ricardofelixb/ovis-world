extends Node3D

signal cue_played(stem: String, caption: String)

const SessionState = preload("res://core/session.gd")
const Updates = preload("res://core/interaction/lead_updates.gd")
const Board = preload("res://core/presentation/operations_board.gd")
const Contract = preload("res://core/world_contract.gd")
const SOUND_LAYER := 1 << 16
const Weather = preload("res://worlds/shared/weather.gd")
const TimeOfDay = preload("res://worlds/shared/time_of_day.gd")
const RoomTyping = preload("res://core/audio/room_typing.gd")
const STEMS := "res://core/audio/stems/"

# Agent key -> current-floor desk, or null for caption-only events.
# Without a resolver, all agents share the mounted desk.
var desk_for_agent: Callable
var _ambience: Node
var _desk: Vector3
var _lift_chime_position := Vector3(0, 1.7, 5.48)
var _session: SessionState
var _caption: Callable
var _updates: Updates
var _bell_after := {}
var _flips := 0
var _voices := {}
var _keys := preload("pane_foley.gd").new()
var _room_typing: RoomTyping
var _zones: Array[CollisionShape3D] = []


# Godot releases stopped voices on a later mix, which may never run at shutdown.
# A movie still records audio with the Dummy driver.
static func has_output() -> bool:
	return DisplayServer.get_name() != "headless" or AudioServer.get_driver_name() != "Dummy" \
		or not Engine.get_write_movie_path().is_empty()


func add_source(stem: String, bus: StringName, point: Vector3, db: float, bed := false) -> AudioStreamPlayer3D:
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


func add_window_bed(spread: Node3D, stem: String, point: Vector3, panorama_width: float) -> Array[AudioStreamPlayer3D]:
	var primary := add_source(stem, &"Glass", point, -80, true)
	# The wings are farther from the main desks than the original source.
	primary.unit_size = 7.0
	var bed: Array[AudioStreamPlayer3D] = [primary]
	# Keep the original spot and fill the rest of the window wall.
	for pane: int in [-2, -1, 1]:
		var voice := primary.duplicate() as AudioStreamPlayer3D
		voice.position.x = pane * panorama_width / 4.0
		voice.pitch_scale = 1.0 + pane * 0.002
		spread.add_child(voice, true)
		if has_output():
			voice.play((pane + 3) * 0.137)
		bed.append(voice)
	return bed


func set_bed_gain(bed: Array[AudioStreamPlayer3D], gain: float) -> void:
	if bed.is_empty():
		return
	# Split power, not amplitude, across the decorrelated loops.
	var level := gain / sqrt(bed.size())
	if not is_equal_approx(bed[0].volume_linear, level):
		for voice in bed:
			voice.volume_linear = level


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
	_zones.append(volume)


# Sample the same boxes without sending speech to the Ambience return.
func zone_send_at(point: Vector3) -> float:
	var send := 0.0
	for volume in _zones:
		var area := volume.get_parent() as Area3D
		var size := (volume.shape as BoxShape3D).size
		if area.reverb_bus_enabled and AABB(-size * 0.5, size).has_point(volume.to_local(point)):
			send = maxf(send, area.reverb_bus_amount)
	return send


func mount(room: Node3D, weather: Weather, clock: TimeOfDay) -> void:
	var profile := Contract.profile_of(room)
	var slot := Contract.find_anchor(room, "desk_slot_*")
	_desk = slot.global_position + Vector3.UP if slot else Vector3.UP
	_lift_chime_position = profile.lift_chime_position
	for spec: Dictionary in profile.sound_zones:
		var anchor := Contract.find_anchor(room, str(spec.get("anchor", "")))
		if anchor:
			var zone_size: Vector3 = spec.get("size", Vector3(4, 4, 6))
			var zone_send: float = spec.get("send", 0.15)
			_zone(anchor, zone_size, zone_send)
	if room.has_method(&"mount_ambience"):
		var mounted: Variant = room.call(&"mount_ambience", self, weather, clock)
		if mounted is Node:
			_ambience = mounted
			add_child(_ambience)


func _process(delta: float) -> void:
	if _ambience and _ambience.has_method(&"advance"):
		_ambience.call(&"advance", delta)


func bind_events(session: SessionState, board: Node3D, caption: Callable, updates: Updates, finish_announced := Signal()) -> void:
	_session = session
	_caption = caption
	_pool("lift_chime", &"Cues", _lift_chime_position, 0)
	_pool("split_flap", &"Foley", board.global_position, -9, 6)
	_pool("attention_bell", &"Cues", _desk, 0, 3)
	_pool("completion_chirp", &"Cues", _desk, 0, 3)
	for i in range(1, 5):
		_pool("key_%d" % i, &"Foley", _desk, -21)
	_updates = updates
	# Without a HUD, retain the immediate desk-only cues.
	updates.updated.connect(_updated.bind(finish_announced.is_null()))
	if not finish_announced.is_null():
		finish_announced.connect(_announce.bind(Updates.FINISHED))
	updates.cleared.connect(_clear)
	board.connect("flipped", func() -> void: _flips += 1)
	session.link.received.connect(_received)
	session.focus_changed.connect(_on_focus_changed)


func _on_focus_changed(_key: String) -> void:
	_keys.clear()


func _exit_tree() -> void:
	if _session:
		if _session.link.received.is_connected(_received):
			_session.link.received.disconnect(_received)
		if _session.focus_changed.is_connected(_on_focus_changed):
			_session.focus_changed.disconnect(_on_focus_changed)
	for player: AudioStreamPlayer3D in find_children("*", "AudioStreamPlayer3D", true, false):
		if player.playing:
			player.stop()


func bind_room_typing(binder: Node) -> void:
	if not _session or not is_instance_valid(binder):
		return
	if not is_instance_valid(_room_typing):
		_room_typing = RoomTyping.new()
		add_child(_room_typing)
	_room_typing.bind(_session, binder)


# Each player has one voice. Separate players let simultaneous row changes
# start in the same physics tick without overwriting a pending play().
func _pool(stem: String, bus: StringName, point: Vector3, db: float, count := 1) -> void:
	var player := add_source(stem, bus, point, db)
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


func _clear() -> void:
	_flips = 0
	_keys.clear()


func _received(frame: Dictionary) -> void:
	if is_inside_tree() and str(frame.type).begins_with("desk.terminal.") and _updates.live():
		_terminal(frame)


func _updated(previous: Dictionary, alerts: Dictionary, immediate_finishes: bool) -> void:
	# Flips are anonymous. Helper rows, reordering and summaries add no voices.
	var agents := _session.mirror.agents
	for key: String in previous:
		if not _flips:
			break
		var before: Dictionary = previous[key]
		var current: Dictionary = agents[key]
		if _lead_changed(before, current):
			_flips -= 1
			_play("split_flap", "[board] updated")
	_flips = 0
	for key: String in alerts:
		var kind: String = alerts[key]
		if immediate_finishes or kind != Updates.FINISHED:
			_announce(key, kind)


static func _lead_changed(before: Dictionary, current: Dictionary) -> bool:
	for field: String in ["attention", "needsYou", "pendingPrompt", "workspaceLabel", "machineId"]:
		if before.get(field) != current.get(field):
			return true
	return Board.agent_label(before) != Board.agent_label(current)


func _terminal(frame: Dictionary) -> void:
	var key := _session.focused_agent_key
	# Session has already followed a handoff by the time we see the status.
	if key.is_empty() or key != _session.desk_agent_key or frame.get("next_agent_key", frame.agent_key) != key:
		return
	var agent: Dictionary = _session.mirror.agents.get(key, {})
	var working: bool = agent.get("attention") == "working" and not agent.get("needsYou", false)
	if Updates.lead(agent) and _keys.stroke(frame) and working:
		_play("key_%d" % randi_range(1, 4), "", key)


func _announce(key: String, kind: String) -> void:
	var agent: Dictionary = _session.mirror.agents.get(key, {})
	if agent.is_empty() or _session.is_agent_hidden(agent):
		return
	var who := Board.agent_label(agent)
	if kind == Updates.FINISHED:
		_play("completion_chirp", "[chirp] %s finished" % who, key)
	else:
		var now := Time.get_ticks_msec()
		if now >= _bell_after.get(key, 0):
			_bell_after[key] = now + 60000
			_play("attention_bell", "[bell] %s needs you" % who, key)
