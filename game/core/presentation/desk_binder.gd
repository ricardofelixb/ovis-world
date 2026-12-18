extends Node

signal needs_you_changed(count: int)

const SessionState = preload("res://core/session.gd")
const WorldContract = preload("res://core/world_contract.gd")
const HERO := "res://worlds/meridian/desk/hero_desk.tscn"

var desk: Node3D
var cues := preload("desk_cues.gd").new()
var needs_you := 0
var board := preload("operations_board.gd").new()
var rack := preload("helper_rack.gd").new()
var _next_age := 0
var _helpers := 0
var _stale := false
var _session: SessionState
var _slot: Node3D
var _path: String
var _preferred: String


func mount(session: SessionState, room: Node3D, path := "user://desk_assignments.cfg") -> void:
	_session = session
	_slot = WorldContract.find_anchor(room, "desk_slot_*")
	session.desk_in_range = _in_range
	_path = path
	var cfg := ConfigFile.new()
	if cfg.load(path) == OK:
		_preferred = str(cfg.get_value("desk", _slot.name, ""))
	if room.scene_file_path == "res://worlds/meridian/meridian.tscn" and ResourceLoader.exists(HERO):
		desk = _slot.get_node_or_null("HeroDesk") as Node3D
		if not desk:
			desk = (load(HERO) as PackedScene).instantiate() as Node3D
			_slot.add_child(desk)
		cues.mount(desk)
	WorldContract.find_anchor(room, "rack").add_child(rack)
	rack.position.z = 0.33 if desk else 0.44
	if not desk:
		rack.scale = Vector3(0.38, 0.8, 1)
	WorldContract.find_anchor(room, "board").add_child(board)
	board.position = Vector3(0, 1.325, 0.28) if desk else Vector3(0, 0, 0.10)
	board.called.connect(func(key: String) -> void: bind(_slot.name, key))
	session.link.state_changed.connect(_refresh)
	session.link.received.connect(_received)
	session.focus_changed.connect(_focus_changed)
	session.mirror.changed.connect(_refresh)
	_refresh()


func bind(slot: StringName, agent_key: String) -> void:
	if slot != _slot.name or not _session.mirror.agents.has(agent_key):
		return
	if _session.focused_agent_key != agent_key:
		_session.focus("")
	_preferred = agent_key
	var cfg := ConfigFile.new()
	cfg.set_value("desk", slot, agent_key)
	if cfg.save(_path) != OK:
		push_warning("Could not save desk assignment")
	_refresh()


func _focus_changed(key: String) -> void:
	if not key.is_empty():
		_preferred = key
	_refresh()
	if key.is_empty() or cues.pose == &"unknown" or _session.link.state != SessionState.Link.State.READY:
		return
	var agent: Dictionary = _session.mirror.agents.get(key, {})
	if agent.get("attention") == "done" and agent.get("finish") and not agent.get("finishSeen", false):
		_session.link.send({"v":1, "type":"seen.share", "agent_key":key, "finish":agent.finish})


func _refresh() -> void:
	if not is_inside_tree():
		return
	var agents := _session.mirror.agents
	var key := _session.desk_agent_key
	if _session.focused_agent_key.is_empty() and agents.has(_preferred):
		key = _preferred
	elif not agents.is_empty() and not agents.has(key):
		key = str(agents.keys()[0])
	_session.desk_agent_key = key
	_slot.set_meta(&"agent_key", key)
	var link := _session.link
	var stale := link.state == SessionState.Link.State.RECONNECTING or link.host_state == "reconnecting"
	stale = stale or (_session.mirror.rev >= 0 and _session.mirror.needs_snapshot)
	var count := 0
	var helpers := 0
	for agent: Dictionary in agents.values():
		if agent.get("parentKey") and agent.get("attention") == "working" and agent.get("freshness", "live") == "live":
			helpers += 1
		if agent.get("needsYou", false):
			count += 1
	if count != needs_you:
		needs_you = count
		needs_you_changed.emit(count)
	_helpers = helpers
	_stale = stale
	var occupant: Dictionary = agents.get(key, {})
	cues.apply(occupant, stale, _session.reduced_motion)
	rack.update(helpers, stale, _session.reduced_motion)
	if _session.focused_agent_key != key:
		cues.output(0, Color.BLACK)
	board.reduced = _session.reduced_motion
	board.set_process_unhandled_input(_session.focused_agent_key.is_empty())
	board.update(agents, _session.mirror.machines, count, helpers, stale, roundi(Time.get_unix_time_from_system() * 1000))
	_next_age = Time.get_ticks_msec() + 5000


func _received(frame: Dictionary) -> void:
	if frame.type == "link.state":
		_refresh()


func _process(_delta: float) -> void:
	var now_ms := Time.get_ticks_msec()
	if now_ms >= _next_age and board.visible:
		_next_age = now_ms + 5000
		board.update(_session.mirror.agents, _session.mirror.machines, needs_you, _helpers, _stale, roundi(Time.get_unix_time_from_system() * 1000))
	var camera := get_viewport().get_camera_3d()
	if camera and _slot:
		cues.gaze(camera.global_position, camera.global_position.distance_to(_slot.global_position))
	if not _session.focused_agent_key.is_empty() and not _in_range():
		_session.focus("")


func _in_range() -> bool:
	var camera := get_viewport().get_camera_3d()
	return camera and camera.global_position.distance_to(_slot.global_position) <= 8.0


func output(agent_key: String, bytes_per_second: float, spill_color: Color) -> void:
	if not _in_range():
		_session.focus("")
		return
	if cues.steam and not agent_key.is_empty() \
			and agent_key == _session.focused_agent_key and agent_key == _session.desk_agent_key:
		cues.output(clampf(bytes_per_second / 512.0, 0, 1), spill_color)
