extends Node3D

const Desktop = preload("res://core/interaction/desktop.gd")
const SessionState = preload("res://core/session.gd")
const Rig = preload("rig.gd")
const Travel = preload("travel/travel.gd")
const Reader = preload("reading/reader.gd")

var travel := Travel.new()
var reader := Reader.new()
var _reading := false
var _enlarged := false
var _pressed := false
var _zoomed := false
var _scroll_wait := 0.0
var _hover := ""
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
	add_child(reader)
	reader.setup(session, desktop._binder, rig.eye, desktop.pointer, desktop.terminal)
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
	var reference := _desktop._arrival.global_position if _in_cab else Vector3.INF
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
	reader.release()
	_reading = false
	_enlarged = false
	_pressed = false
	_zoomed = false
	_scroll_wait = 0.0
	_hover = ""


func _read(delta: float, click: bool) -> void:
	if not reader.validate():
		cancel()
		return
	if click:
		_enlarged = not _enlarged
		reader.enlarge(_enlarged)
	if _rig.left.trigger >= 0.75:
		reader.request_grant()
	if _rig.left.stick_click:
		reader.follow()
	var y := _rig.right.stick.y
	if absf(y) < Travel.NEUTRAL:
		_zoomed = false
	elif absf(y) >= Travel.ENGAGE and not _zoomed:
		_zoomed = true
		reader.zoom(signi(roundi(y)))
	var stick := _rig.left.stick
	_scroll_wait -= delta
	if stick.length() < Travel.NEUTRAL:
		_scroll_wait = 0.0
	elif stick.length() >= Travel.ENGAGE and _scroll_wait <= 0.0:
		reader.scroll(Vector2i(roundi(stick.x * 4), -roundi(stick.y * 3)))
		_scroll_wait = 0.12


func advance(delta: float) -> void:
	if not _rig.focused or not _rig.input_active or not _session.has_input_focus or not _desktop.lift.done \
		or not _desktop._link_ready() or _session.link.host_state != "connected":
		if _armed or _reading or travel.relocating:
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
		var right := _rig.right
		var click := not _pressed and right.trigger >= 0.75
		_pressed = click or (_pressed and right.trigger > 0.15)
		var ray := Reader.Aim.new(right.global_position, -right.global_basis.z, _pressed, &"right")
		_hover = reader.aim(ray)
		if _reading:
			_read(delta, click)
			return
		if reader.focus_intent():
			travel.cancel_input()
			_reading = true
			_armed = false
			return
		# The cab is outside Walk. Physical exit needs no origin adjustment.
		if _in_cab and travel._floor.ready() and travel._floor.on_floor(_desktop._feet()):
			_in_cab = false
		if _in_cab and _rig.left.stick.y >= Travel.ENGAGE:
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
