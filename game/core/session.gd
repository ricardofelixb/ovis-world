extends Node

signal focus_changed(agent_key: String)
signal input_focus_changed(active: bool)

const Link = preload("res://core/link/link.gd")
const Launcher = preload("res://platform/companion_launcher.gd")

var link := Link.new()
var mirror := link.mirror
var focused_agent_key := ""
var desk_agent_key := ""
var has_input_focus: bool:
	get: return _application_focused and _window_focused
var desk_in_range: Callable
var desk_for_agent: Callable
var comfort := preload("res://core/settings/comfort.gd").new()
var reduced_motion := false
var note_bookmarks: Dictionary[String, String] = {}
var note_carets: Dictionary[String, Vector2i] = {}
var graphics := preload("res://core/settings/presets.gd").new()
var terminal_view := preload("res://core/terminal/terminal_view.gd").new()
var _launcher: Launcher
var _contrast := CanvasLayer.new()
# One source can regain focus before the other, without making input safe yet.
var _application_focused := true
var _window_focused := true


func _init() -> void:
	comfort.changed.connect(_apply_comfort)
	terminal_view.name = "TerminalView"
	add_child(terminal_view)
	_setup_contrast()
	link.received.connect(_terminal_frame)
	link.terminal_image.connect(terminal_view.receive_image)
	link.state_changed.connect(_link_changed)


func _terminal_frame(frame: Dictionary) -> void:
	if focused_agent_key.is_empty() or frame.get("agent_key") != focused_agent_key:
		return
	if frame.type == "desk.terminal.status" and frame.get("message") == "Terminal changed":
		# A replacement (even under the same key) needs a new selection.
		depart()
		return
	terminal_view.receive(frame)


func _link_changed() -> void:
	# A new peer has no grant. Never replay a watch or share seen again.
	if not focused_agent_key.is_empty():
		desk_agent_key = ""
		focused_agent_key = ""
		terminal_view.clear()
		graphics.focus_monitor()
		focus_changed.emit("")


func _exit_tree() -> void:
	graphics.focus_monitor()


func _notification(what: int) -> void:
	var was_focused := has_input_focus
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_IN:
			_application_focused = what == NOTIFICATION_APPLICATION_FOCUS_IN
		NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_IN:
			_window_focused = what == NOTIFICATION_WM_WINDOW_FOCUS_IN
	if was_focused != has_input_focus:
		input_focus_changed.emit(has_input_focus)


func has_live_snapshot() -> bool:
	return link.state == Link.State.READY and link.host_state != "reconnecting" and not mirror.needs_snapshot


func is_machine_hidden(machine_id: String) -> bool:
	return comfort.is_machine_hidden(machine_id)


func is_agent_hidden(agent: Dictionary) -> bool:
	return comfort.is_agent_hidden(agent)


func visible_machines() -> Dictionary:
	if comfort.hidden_machines.is_empty():
		return mirror.machines
	var result := {}
	for id: String in mirror.machines:
		if not comfort.is_machine_hidden(id):
			result[id] = mirror.machines[id]
	return result


func visible_agents() -> Dictionary:
	if comfort.hidden_machines.is_empty():
		return mirror.agents
	var result := {}
	for key: String in mirror.agents:
		var agent: Dictionary = mirror.agents[key]
		if not comfort.is_agent_hidden(agent):
			result[key] = agent
	return result


func speech_supported() -> bool:
	if not has_live_snapshot():
		return false
	for machine: Dictionary in visible_machines().values():
		if machine.get("freshness") == "live" and machine.get("speech", false):
			return true
	return false


func _setup_contrast() -> void:
	terminal_view.add_child(_contrast)
	var filter := ColorRect.new()
	_contrast.add_child(filter)
	filter.mouse_filter = Control.MOUSE_FILTER_IGNORE
	filter.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var material := ShaderMaterial.new()
	material.shader = preload("settings/contrast.gdshader")
	filter.material = material
	_apply_comfort()


func _apply_comfort() -> void:
	reduced_motion = comfort.enabled("reduce_motion")
	if _contrast.visible != comfort.enabled("terminal_high_contrast"):
		_contrast.visible = not _contrast.visible
		# Repaints the monitor texture, or the screens that cover it.
		terminal_view.high_contrast = _contrast.visible


# Only the desktop entry point starts a companion. Headless scene tests and
# shot fixtures can use Session without spawning a process or opening a host.
func start_desktop() -> void:
	if _launcher:
		return
	_launcher = Launcher.new()
	_launcher.link = link
	add_child(_launcher)


# The next engine waits for this PID to exit before starting its companion.
func stop_desktop() -> int:
	if not _launcher:
		return -1
	depart()
	var pid := _launcher.pid
	_launcher.free() # CompanionLauncher._exit_tree sends bye and closes its pipes.
	_launcher = null
	return pid


func depart() -> void:
	desk_agent_key = ""
	focus("")


func focus(agent_key: String) -> void:
	if not agent_key.is_empty() and desk_in_range.is_valid() and not desk_in_range.call(agent_key):
		return
	if agent_key == focused_agent_key:
		return
	terminal_view.clear()
	focused_agent_key = agent_key
	var monitor: MeshInstance3D
	if not agent_key.is_empty():
		desk_agent_key = agent_key
		if desk_for_agent.is_valid():
			var desk: Node3D = desk_for_agent.call(agent_key)
			if desk:
				monitor = desk.get_node_or_null("monitor_surface") as MeshInstance3D
	if monitor:
		terminal_view.mount(monitor)
	graphics.focus_monitor(monitor)
	if link.state == Link.State.READY:
		link.send({"v": 1, "type": "focus.set", "agent_key": null if agent_key.is_empty() else agent_key})
	focus_changed.emit(agent_key)
