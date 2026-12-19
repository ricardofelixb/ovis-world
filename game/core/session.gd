extends Node

signal focus_changed(agent_key: String)
signal input_focus_changed(active: bool)

const Board = preload("res://core/presentation/operations_board.gd")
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
	link.state_changed.connect(_link_changed)


func _terminal_frame(frame: Dictionary) -> void:
	if focused_agent_key.is_empty() or frame.get("agent_key") != focused_agent_key:
		return
	if frame.type == "desk.terminal.status" and frame.has("next_agent_key"):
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
		if terminal_view.render_target_update_mode == SubViewport.UPDATE_DISABLED:
			terminal_view.render_target_update_mode = SubViewport.UPDATE_ONCE


# Only the desktop entry point starts a companion. Headless scene tests and
# shot fixtures can use Session without spawning a process or opening a host.
func start_desktop() -> void:
	if _launcher:
		return
	_launcher = Launcher.new()
	_launcher.link = link
	add_child(_launcher)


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
		var agent: Dictionary = mirror.agents.get(agent_key, {})
		terminal_view.observing_helper = Board._helper(agent)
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
