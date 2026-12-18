extends Node

const SessionState = preload("res://core/session.gd")
const WorldContract = preload("res://core/world_contract.gd")
const HERO := "res://worlds/meridian/desk/hero_desk.tscn"

var desk: Node3D
var _session: SessionState
var _slot: Node3D
var _path: String
var _preferred: String


func mount(session: SessionState, room: Node3D, path := "user://desk_assignments.cfg") -> void:
	_session = session
	_slot = WorldContract.find_anchor(room, "desk_slot_*")
	_path = path
	var cfg := ConfigFile.new()
	if cfg.load(path) == OK:
		_preferred = str(cfg.get_value("desk", _slot.name, ""))
	if room.scene_file_path == "res://worlds/meridian/meridian.tscn" and ResourceLoader.exists(HERO):
		desk = _slot.get_node_or_null("HeroDesk") as Node3D
		if not desk:
			desk = (load(HERO) as PackedScene).instantiate() as Node3D
			_slot.add_child(desk)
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
