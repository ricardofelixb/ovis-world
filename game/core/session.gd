extends Node

signal focus_changed(agent_key: String)

const Link = preload("res://core/link/link.gd")
const Launcher = preload("res://platform/companion_launcher.gd")

var link := Link.new()
var mirror := link.mirror
var focused_agent_key := ""
var desk_agent_key := ""
var desk_in_range: Callable
var reduced_motion := false
var graphics := preload("res://core/settings/presets.gd").new()
var terminal_view := SubViewport.new()
var _launcher: Launcher


func _init() -> void:
	terminal_view.name = "TerminalView"
	terminal_view.disable_3d = true
	add_child(terminal_view)


# Only the desktop entry point starts a companion. Headless scene tests and
# shot fixtures can use Session without spawning a process or opening a host.
func start_desktop() -> void:
	if _launcher:
		return
	_launcher = Launcher.new()
	_launcher.link = link
	add_child(_launcher)


func focus(agent_key: String) -> void:
	if not agent_key.is_empty() and desk_in_range.is_valid() and not desk_in_range.call():
		return
	if agent_key == focused_agent_key:
		return
	focused_agent_key = agent_key
	if not agent_key.is_empty():
		desk_agent_key = agent_key
	if link.state == Link.State.READY:
		link.send({"v": 1, "type": "focus.set", "agent_key": null if agent_key.is_empty() else agent_key})
	focus_changed.emit(agent_key)
