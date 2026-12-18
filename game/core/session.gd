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
var terminal_view := preload("res://core/terminal/terminal_view.gd").new()
var _launcher: Launcher


func _init() -> void:
	terminal_view.name = "TerminalView"
	add_child(terminal_view)
	link.received.connect(_terminal_frame)
	link.state_changed.connect(_link_changed)


func _ready() -> void:
	get_tree().node_added.connect(_mount_monitor)


func _mount_monitor(node: Node) -> void:
	if node.name == &"monitor_surface" and node is MeshInstance3D and node.get_parent().name == &"HeroDesk":
		# HeroDesk installs its idle texture in _ready, before we take the glass.
		node.get_parent().ready.connect(terminal_view.mount.bind(node), CONNECT_ONE_SHOT)


func _terminal_frame(frame: Dictionary) -> void:
	if focused_agent_key.is_empty() or frame.get("agent_key") != focused_agent_key:
		return
	if frame.type == "desk.terminal.status" and frame.has("next_agent_key"):
		# Already switched on the companion. Only explicit selections emit
		# focus_changed, which can authorize sharing a finish receipt.
		focused_agent_key = frame.next_agent_key
		desk_agent_key = focused_agent_key
	terminal_view.receive(frame)


func _link_changed() -> void:
	terminal_view.clear()
	if link.state != Link.State.READY or focused_agent_key.is_empty():
		return
	# The new peer has no focus. Never replay a stale selection or share seen again.
	if focused_agent_key != desk_agent_key or not _in_range():
		focused_agent_key = ""
		focus_changed.emit("")
		return
	link.send({"v": 1, "type": "focus.set", "agent_key": focused_agent_key})


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		focus("")


# Only the desktop entry point starts a companion. Headless scene tests and
# shot fixtures can use Session without spawning a process or opening a host.
func start_desktop() -> void:
	if _launcher:
		return
	_launcher = Launcher.new()
	_launcher.link = link
	add_child(_launcher)


func _in_range() -> bool:
	return not desk_in_range.is_valid() or desk_in_range.call()


func focus(agent_key: String) -> void:
	if not agent_key.is_empty() and not _in_range():
		return
	if agent_key == focused_agent_key:
		return
	terminal_view.clear()
	focused_agent_key = agent_key
	if not agent_key.is_empty():
		desk_agent_key = agent_key
	if link.state == Link.State.READY:
		link.send({"v": 1, "type": "focus.set", "agent_key": null if agent_key.is_empty() else agent_key})
	focus_changed.emit(agent_key)
