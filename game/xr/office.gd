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
var _in_cab := true
var _from_floor := 0
var _destination: Travel.Destination
var _alert := ""


func setup(desktop: Desktop, session: SessionState, rig: Rig) -> void:
	name = "QuestOffice"
	_desktop = desktop
	_session = session
	_rig = rig
	add_child(travel)
	travel.bind_rig(rig, rig.eye)
	_bind_floor()
	travel.relocation_finished.connect(_landed)
	desktop.xr_cover = _cover
	desktop.xr_place = _place
	rig.cancelled.connect(cancel)
	desktop.xr_frame.connect(advance)


func _bind_floor() -> void:
	travel.bind_floor(_desktop.walk, _desktop.walk.floor_plan, _desktop.pointer)


func _arrival() -> Travel.Destination:
	var at := _desktop._arrival.global_position
	return Travel.Destination.new(at, Vector3.INF, at)


func _cover() -> void:
	if not travel.request_relocation(_visit):
		_desktop._interrupt_visit()


func _visit() -> Travel.Destination:
	if _alert and _desktop.notice.next_target() != _alert:
		return null
	_from_floor = _desktop._binder.current_floor
	_desktop._visit()
	return _destination


func _place(target: Desktop.Target, approach: Vector3) -> bool:
	if not preload("reading/station_pointer.gd").monitor(target, _desktop._binder, _session):
		return false
	var reference := Vector3.INF
	if _from_floor != _desktop._binder.current_floor:
		_bind_floor()
		reference = _desktop._arrival.global_position
	_destination = Travel.Destination.new(approach, target.bounds.get_center(), reference)
	return true


func _landed(applied: bool) -> void:
	if applied:
		_in_cab = false
	var binder := _desktop._binder
	if _from_floor and binder.current_floor != _from_floor:
		if applied:
			_desktop._announce_floor()
			if _desktop.audio:
				_desktop.audio.lift_opened()
		else:
			binder.travel(_from_floor)
			_bind_floor()
	if applied and _desktop.xr_landed.is_valid():
		_desktop.xr_landed.call()
	_desktop.xr_landed = Callable()
	_desktop._interrupt_visit()
	_destination = null
	_from_floor = 0
	_alert = ""
	_armed = false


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
	if _rig.right.secondary:
		cancel()
		return
	if not travel.relocating:
		# Lift leaves the user in the cab, outside Walk. Step out once, under
		# cover, unless the wearer already walked onto the navigation map.
		if _in_cab and travel._floor.ready():
			_in_cab = not travel._floor.on_floor(_desktop._feet())
		if _in_cab:
			travel.request_relocation(_arrival)
		elif _rig.right.stick_click:
			_alert = _desktop.notice.next_target()
			_desktop._jump_to(_alert)
		elif maxf(_rig.left.grip, _rig.right.grip) >= 0.75:
			_desktop._hop_lead(1 if _rig.right.grip > _rig.left.grip else -1)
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
