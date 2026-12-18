extends Node3D

signal opened

const Link = preload("res://core/link/link.gd")
const SessionState = preload("res://core/session.gd")
const CAB := Vector3(0, 0, 1.42)
const RETRY := "Ovis unreachable, retrying"

var done := false
var floor_number := 0
var status := Label3D.new()
var _digits := Label3D.new()
var _port: Node3D
var _starboard: Node3D
var _body: Node3D
var _arrival: Vector3
var _black := ColorRect.new()
var _link: Link
var _elapsed := 0.0
var _changed := 0.0
var _opening := -1.0
@onready var _session := get_node("/root/Session") as SessionState


func start(room: Node3D, user: Node3D, eye: Camera3D, link: Link) -> void:
	_link = link
	_body = user
	_arrival = user.global_position
	user.global_position += CAB
	var shot := room.get_node_or_null("shot_arrival") as Camera3D
	eye.fov = shot.fov if shot else 63.0
	_port = room.get_node_or_null("Studio/PortDoor") as Node3D
	_starboard = room.get_node_or_null("Studio/StarboardDoor") as Node3D
	var layer := CanvasLayer.new()
	add_child(layer)
	layer.add_child(_black)
	_black.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_black.color = Color.BLACK
	global_position = _arrival + Vector3(0, 1.68, 0.385)
	for label: Label3D in [_digits, status]:
		add_child(label)
		label.font_size = 96
		label.outline_size = 0
		label.modulate = Color("ffda92")
		label.pixel_size = 0.00165 if label == _digits else 0.00031
	status.position.y = -0.16
	var light := OmniLight3D.new()
	light.light_color = Color("ffbe7c")
	light.position = Vector3(0, 0.63, 0.85)
	light.omni_range = 2.4
	light.light_specular = 0.0
	add_child(light)
	advance(0)


func advance(delta: float) -> void:
	if done:
		return
	_elapsed += delta
	_black.color.a = 1 - smoothstep(0.04, 0.48, _elapsed)
	var ready := _link.state == Link.State.READY
	var connected := ready and _link.host_state == "connected"
	var model := connected and not _link.mirror.needs_snapshot
	var target := 41 if model else 40 if connected else 39 if ready else 0
	if target < floor_number:
		floor_number = target
	elif target > floor_number and _elapsed - _changed >= 0.32:
		floor_number = maxi(39, floor_number + 1)
		_changed = _elapsed
	_digits.text = str(floor_number) if floor_number else "· ·"
	status.text = "M  E  R  I  D  I  A  N" if floor_number == 41 else "Connecting"
	if _link.state == Link.State.RECONNECTING or (ready and _link.host_state == "reconnecting"):
		status.text = RETRY
	elif ready and _link.host_state in ["Ovis not configured", "Ovis needs a token"]:
		status.text = _link.host_state
	elif _link.state == Link.State.INCOMPATIBLE:
		status.text = _link.status()
	if _opening < 0 and ((floor_number == 41 and _elapsed - _changed >= 0.25) or _elapsed >= 2.2):
		_opening = _elapsed
		opened.emit()
	var t := maxf(0, _elapsed - _opening) if _opening >= 0 else 0.0
	var closed := 1 - smoothstep(0.08, 0.94, t)
	if _port and _starboard:
		_port.position.x = 1.21 * closed
		_starboard.position.x = -1.21 * closed
	_digits.modulate.a = 1 - smoothstep(0, 0.16, t)
	status.modulate.a = _digits.modulate.a
	var progress := smoothstep(0.38, 1.33, t)
	if _session.reduced_motion:
		progress = 1.0 if t >= 0.94 else 0.0
	_body.global_position = _arrival + CAB * (1 - progress)
	done = progress >= 1
	visible = not done
