extends Node3D

signal opened

const Link = preload("res://core/link/link.gd")
const SessionState = preload("res://core/session.gd")
const StartingFloor = preload("starting_floor.gd")
const PrCard = preload("res://core/presentation/pr_card.gd")
const CAB := Vector3(0, 0, 1.42)
const RETRY := "herdr-core unreachable, retrying"

var done := false
var floor_number := 1
var status := Label3D.new()
var _digits := Label3D.new()
var _port: Node3D
var _starboard: Node3D
var _body: Node3D
var _eye: Camera3D
const Rig = preload("res://xr/rig.gd")
var _rig: Rig
var _warmup_cam: Camera3D
var _warmup_step := 0
var _arrival: Vector3
var _black := ColorRect.new()
var _link: Link
var _elapsed := 0.0
var _ready_at := -1.0
var _opening := -1.0
var _saw_connected := false
var _pending: StartingFloor
@onready var _session := get_node("/root/Session") as SessionState


func start(room: Node3D, user: Node3D, eye: Camera3D, link: Link, rig: Rig = null) -> void:
	_rig = rig
	set_process_input(false)
	_link = link
	_body = user
	_eye = eye
	_arrival = user.global_position
	user.global_position += CAB
	var shot := room.get_node_or_null("shot_arrival") as Camera3D
	if not _rig:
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
	# Pre-warm 360-degree Vulkan pipelines behind the opaque arrival curtain so
	# first-turn camera sweeps do not stall compiling materials mid-walk.
	if not _rig and DisplayServer.get_name() != "headless" and RenderingServer.get_current_rendering_method() == "forward_plus":
		_warmup_cam = Camera3D.new()
		_warmup_cam.fov = 115.0
		_warmup_cam.far = 5000.0
		add_child(_warmup_cam)
		_warmup_cam.global_position = Vector3(0.0, 1.65, 0.0)
		_warmup_cam.make_current()
		# The boards are still empty now, and fill once the player is walking.
		var cards := PrCard.looks()
		_warmup_cam.add_child(cards)
		cards.position = Vector3(0, -0.4, -1)
		_warmup_step = 0
	advance(0)


func _exit_tree() -> void:
	_finish_warmup()


func _finish_warmup() -> void:
	if is_instance_valid(_warmup_cam):
		_warmup_cam.free()
	_warmup_cam = null
	if not _rig and is_instance_valid(_eye):
		_eye.make_current()


func restore(preference: StartingFloor) -> void:
	_pending = preference
	set_process_input(not _rig)


func cancel_restore() -> void:
	_pending = null
	set_process_input(false)


func _input(event: InputEvent) -> void:
	if not event.is_pressed():
		return
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.is_echo() or key.keycode in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META, KEY_CAPSLOCK]:
			return
		cancel_restore()
	elif event is InputEventJoypadButton:
		cancel_restore()


# The first snapshot may be empty, and overflow can follow in a patch.
# Allow a primary-floor fallback only once the doors start to open.
func destination(current: int) -> int:
	if not _pending:
		return 0
	if current != 1 or _link.state == Link.State.RECONNECTING or _link.host_state == "reconnecting":
		cancel_restore()
		return 0
	if _link.state != Link.State.READY or _link.host_state != "connected" or _link.mirror.needs_snapshot:
		return 0
	_saw_connected = true
	var number := _pending.resolve(_opening >= 0 or done)
	if number:
		cancel_restore() # travel emits changed synchronously
		return number
	if done:
		cancel_restore()
	return 0


func advance(delta: float) -> void:
	if done or (_rig and delta > 0 and not _rig.focused):
		return
	if _warmup_cam:
		if _warmup_step < 4:
			_warmup_cam.rotation = Vector3(-0.08, _warmup_step * PI * 0.5, 0.0)
			# Warm both close lamp variants from the library and the east desks.
			# Stay inside the shade's 3.5 m range but beyond the monitor's 1.75 m trigger.
			if _session.graphics.preset == "low":
				if _warmup_step == 2:
					_warmup_cam.global_position = Vector3(-23.6, 1.65, -4.5)
				elif _warmup_step == 3:
					_warmup_cam.global_position = Vector3(3.3, 1.65, 1.25)
			_warmup_step += 1
			_black.color.a = 1.0
			return
		_finish_warmup()
	_elapsed += delta
	var opacity := 1 - smoothstep(0.04, 0.48, _elapsed)
	if _rig:
		_rig.fade(opacity)
	else:
		_black.color.a = opacity
	var ready := _link.state == Link.State.READY
	var connected := ready and _link.host_state == "connected"
	var model := connected and not _link.mirror.needs_snapshot
	if not model:
		_ready_at = -1.0
	elif _ready_at < 0:
		_ready_at = _elapsed
	status.text = "M  E  R  I  D  I  A  N" if model else "Connecting"
	if _link.state == Link.State.RECONNECTING:
		status.text = "Reconnecting to companion"
	elif ready and _link.host_state == "reconnecting":
		status.text = RETRY
	elif ready and _link.host_state == "herdr-core not found":
		status.text = _link.host_state
	elif _link.state == Link.State.INCOMPATIBLE:
		status.text = _link.status()
	if _opening < 0 and ((model and _elapsed - _ready_at >= 0.25) or _elapsed >= 2.2):
		_opening = _elapsed
		opened.emit()
	_digits.text = "%02d" % floor_number
	var t := maxf(0, _elapsed - _opening) if _opening >= 0 else 0.0
	var closed := 1 - smoothstep(0.08, 0.94, t)
	if _rig and _session.reduced_motion:
		closed = 0.0 if t >= 0.94 else 1.0
	if _port and _starboard:
		_port.position.x = 1.21 * closed
		_starboard.position.x = -1.21 * closed
	_digits.modulate.a = 1 - smoothstep(0, 0.16, t)
	status.modulate.a = _digits.modulate.a
	var progress := smoothstep(0.38, 1.33, t)
	if _session.reduced_motion:
		progress = 1.0 if t >= 0.94 else 0.0
	if not _rig:
		_body.global_position = _arrival + CAB * (1 - progress)
	done = progress >= 1
	if done and _saw_connected:
		cancel_restore()
	visible = not done
