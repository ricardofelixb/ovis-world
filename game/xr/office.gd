extends Node3D

const Desktop = preload("res://core/interaction/desktop.gd")
const SessionState = preload("res://core/session.gd")
const Rig = preload("rig.gd")
const Travel = preload("travel/travel.gd")

var travel := Travel.new()
var _desktop: Desktop
var _session: SessionState
var _rig: Rig
var _armed := false


func setup(desktop: Desktop, session: SessionState, rig: Rig) -> void:
	name = "QuestOffice"
	_desktop = desktop
	_session = session
	_rig = rig
	add_child(travel)
	travel.bind_rig(rig, rig.eye)
	travel.bind_floor(desktop.walk, desktop.walk.floor_plan, desktop.pointer)
	rig.cancelled.connect(cancel)
	desktop.xr_frame.connect(advance)


func cancel() -> void:
	_armed = false
	travel.cancel_input()


func advance(delta: float) -> void:
	if not _rig.focused or not _rig.input_active or not _session.has_input_focus or not _desktop.lift.done \
		or not _desktop._link_ready() or _session.link.host_state != "connected":
		if _armed:
			cancel()
		return
	if not _armed:
		if not (_rig.left.neutral() and _rig.right.neutral()):
			return
		_armed = true
	var frame := Travel.InputFrame.new()
	frame.tracking_valid = true
	frame.aim_valid = true
	frame.origin_pose = _rig.global_transform
	frame.aim_pose = _rig.left.global_transform
	frame.move_stick = _rig.left.stick
	frame.turn_stick = _rig.right.stick
	frame.back = _rig.right.secondary
	frame.reduced_motion = _session.reduced_motion
	travel.advance(delta, frame)
