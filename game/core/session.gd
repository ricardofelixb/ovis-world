extends Node

signal focus_changed(agent_key: String)

var focused_agent_key := ""
var reduced_motion := false
var terminal_view := SubViewport.new()


func _init() -> void:
	terminal_view.name = "TerminalView"
	terminal_view.disable_3d = true
	add_child(terminal_view)


func focus(agent_key: String) -> void:
	if agent_key == focused_agent_key:
		return
	focused_agent_key = agent_key
	focus_changed.emit(agent_key)
