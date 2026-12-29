extends Node3D

const Desktop = preload("res://core/interaction/desktop.gd")
const SessionState = preload("res://core/session.gd")
const Rig = preload("rig.gd")
const HandAim = preload("hand_aim.gd")
const Travel = preload("travel/travel.gd")
const Reader = preload("reading/reader.gd")
const HeadsetAudio = preload("headset_audio.gd")

signal exit_requested

enum Menu { NONE, COMFORT, FLOORS }
enum Choice { SNAP, WALK, SEATED, STANDING, RETURN, FLOORS, MIC, EXIT }
const PAGE := 8

var voice: HeadsetAudio
var panel := preload("panel.gd").new()
var _confirm := HeadsetAudio.Confirmation.NONE
var _message_until := 0
var _menu := Menu.NONE
var _page := 0
var _marks: Array[Array] = []
var _at_lift := false
var travel := Travel.new()
var reader := Reader.new()
var _reading := false
var _enlarged := false
var _pressed := false
var _hand := false
var _left := HandAim.new(&"/user/hand_tracker/left")
var _right := HandAim.new(&"/user/hand_tracker/right")
var _zoomed := false
var _scroll_wait := 0.0
var _hover := ""
var _speaker := ""
var _grant_pressed := false
var _follow_pressed := false
var _desktop: Desktop
var _session: SessionState
var _rig: Rig
var _armed := false
var _offline := false
var _in_cab := true
var _from_floor := 0
var _destination: Travel.Destination
var _alert := ""


func setup(desktop: Desktop, session: SessionState, rig: Rig, devices: HeadsetAudio.Devices) -> void:
	name = "QuestOffice"
	_desktop = desktop
	_session = session
	_rig = rig
	voice = HeadsetAudio.new(session, desktop.gaze_voice, desktop.terminal)
	voice.devices = devices
	voice.use_pipewire(devices.capture_launcher())
	voice.speakers.connect_headset(devices)
	rig.eye.add_child(panel)
	desktop.terminal.mic.stereo_indicator = panel.status
	desktop.gaze_voice.mic.stereo_indicator = panel.status
	panel.hide()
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
	desktop._binder.changed.connect(_check_directory)


func _exit_tree() -> void:
	if voice:
		voice.close()
	if is_instance_valid(panel):
		panel.queue_free()


func _bind_floor() -> void:
	travel.bind_floor(_desktop.walk, _desktop.walk.floor_plan, _desktop.pointer)


func _arrival() -> Travel.Destination:
	var at := _desktop._arrival.global_position
	return Travel.Destination.new(at, Vector3.INF, at)


func _check_directory() -> void:
	if _menu != Menu.FLOORS:
		return
	for i in _marks.size():
		if not _matches(_page + i + 1, _marks[i]):
			panel.disable(i)


func _matches(number: int, mark: Array) -> bool:
	var binder := _desktop._binder
	return number <= binder.floors.size() and binder.seating.bookmark(number) == mark


func _floor(number: int, mark: Array) -> Travel.Destination:
	var binder := _desktop._binder
	if not _matches(number, mark) or number == binder.current_floor:
		return null
	_from_floor = binder.current_floor
	_desktop.lift.cancel_restore()
	binder.travel(number)
	if binder.current_floor != number or binder.seating.bookmark(number) != mark:
		return null
	_bind_floor()
	return _arrival()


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
	_hover = ""
	reader.beam.hide()
	_destination = null
	_from_floor = 0
	_alert = ""
	_armed = false


func cancel() -> void:
	_armed = false
	voice.cancel()
	_grant_pressed = false
	_follow_pressed = false
	_hand = false
	_left.reset()
	_right.reset()
	_message_until = 0
	_confirm = HeadsetAudio.Confirmation.NONE
	_menu = Menu.NONE
	_at_lift = false
	panel.show_choices([])
	panel.hide()
	travel.cancel_input()
	reader.release()
	_reading = false
	_enlarged = false
	_pressed = false
	_zoomed = false
	_scroll_wait = 0.0
	_hover = ""


func _read(delta: float, click: bool) -> void:
	if click:
		_enlarged = not _enlarged
		reader.enlarge(_enlarged)
	if _rig.left.trigger < 0.15:
		_grant_pressed = false
	elif not _grant_pressed and _rig.left.trigger >= 0.75:
		_grant_pressed = true
		_message_until = 0
		reader.request_grant()
	if _rig.left.stick_click and not _follow_pressed:
		reader.follow()
	_follow_pressed = _rig.left.stick_click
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


func _floor_name(number: int) -> String:
	var info := _desktop._binder.floors[number - 1]
	return "Floor %02d · " % number + _desktop.picker.fit_name(info.machine, 310, 40)


func _open(menu: Menu) -> void:
	_menu = menu
	_armed = false
	_pressed = false
	var choices := PackedStringArray()
	if menu == Menu.COMFORT:
		var mode := "Smooth" if travel.smooth_walk else "Teleport"
		if _session.reduced_motion:
			mode = "Reduced motion"
		choices = ["Snap · %d°" % travel.snap_degrees, mode, "Seated · recenter", "Standing · recenter", "Return to anchor", "Floors",
			"Disable mic" if voice.permitted else "Allow headset mic", "Exit VR"]
		if _offline:
			choices = ["Exit VR"]
	elif menu == Menu.FLOORS:
		var binder := _desktop._binder
		_marks.clear()
		if _page >= binder.floors.size():
			_page = 0
		for number in range(_page + 1, mini(_page + PAGE, binder.floors.size()) + 1):
			_marks.append(binder.seating.bookmark(number))
			choices.append(_floor_name(number))
		if binder.floors.size() > PAGE:
			choices.append("More floors")
	panel.show_choices(choices)


func _choose(index: int) -> void:
	if _menu == Menu.FLOORS:
		if index >= _marks.size():
			_page += PAGE
			_open(Menu.FLOORS)
		else:
			_open(Menu.NONE)
			travel.request_relocation(_floor.bind(_page + index + 1, _marks[index]))
		return
	match index:
		Choice.EXIT:
			cancel()
			exit_requested.emit()
			return
		Choice.SNAP:
			travel.snap_degrees = Travel.SnapAngle.DEGREES_45 if travel.snap_degrees == Travel.SnapAngle.DEGREES_30 else Travel.SnapAngle.DEGREES_30
		Choice.WALK:
			if not _session.reduced_motion:
				travel.smooth_walk = not travel.smooth_walk
		Choice.SEATED, Choice.STANDING:
			var feet := _desktop._feet()
			var heading := _rig.global_basis * Basis(Vector3.UP, _rig.eye.rotation.y)
			_rig.recenter(index == Choice.SEATED)
			_rig.global_basis = heading * _rig.basis
			_rig.global_position += feet - _desktop._feet()
		Choice.RETURN:
			_open(Menu.NONE)
			travel.request_return()
			return
		Choice.MIC:
			voice.toggle_mic()
		Choice.FLOORS:
			_page = 0
			_open(Menu.FLOORS)
			return
	_open(Menu.COMFORT)


func _speech(ray: Reader.Aim) -> bool:
	var frame := HeadsetAudio.Frame.new()
	frame.tracked = true
	frame.focused = true
	frame.seated = _reading
	frame.target = reader.focused_key if _reading else _hover
	frame.talk = _right.middle if _hand else _rig.right.primary
	frame.replay = not _hand and _rig.left.primary
	frame.trigger = _pressed
	var busy := voice.can_cancel
	if busy:
		if not _reading:
			frame.target = _speaker
			var target: Desktop.Target = _desktop._people.get(_speaker)
			if not target or not reader._visible_from_eye(target) or not Reader.StationPointer.monitor(target, _desktop._binder, _session):
				cancel()
				return true
		if _confirm and panel.point(ray.origin, ray.direction) == 0:
			frame.pointing = _confirm
	elif frame.talk or frame.replay:
		_speaker = frame.target
		if frame.talk:
			panel.status.text = "MIC · starting"
	frame.indicator_visible = panel.status.is_visible_in_tree() and not _rig.cover.visible
	var previous := voice.status
	voice.sample(frame)
	if previous != voice.status:
		_message_until = Time.get_ticks_msec() + 3200
	if voice.confirmation != _confirm:
		_confirm = voice.confirmation
		match _confirm:
			HeadsetAudio.Confirmation.SEND: panel.show_choices(["Send"])
			HeadsetAudio.Confirmation.ENTER: panel.show_choices(["Enter · submit line"])
			_: panel.show_choices([])
	if busy or voice.can_cancel or frame.talk or frame.replay:
		if not busy:
			travel.cancel_input()
		if busy and not voice.can_cancel:
			_armed = false
		reader.beam.hide()
		return true
	return false


func _present() -> void:
	panel.visible = not travel.relocating
	if not panel.visible:
		return
	if _offline:
		if _session.link.state != SessionState.Link.State.READY:
			panel.status.text = "Reconnecting to companion"
		else:
			panel.status.text = "herdr-core not found" if _session.link.host_state == "herdr-core not found" else "Reconnecting to herdr-core"
		if _hand:
			panel.hint.text = "L middle · controls" if _menu == Menu.NONE else "Right pinch · choose    L middle · close"
		else:
			panel.hint.text = "Y · controls" if _menu == Menu.NONE else "Aim + trigger · choose    Y / B · close"
		return
	var title := _floor_name(_desktop._binder.current_floor)
	var hint := "Grips · previous / next    R click · alert    Y · controls"
	if _hand:
		var move := "push to walk" if travel.smooth_walk and not _session.reduced_motion else "teleport"
		hint = "L pinch · %s    R pinch · read    L middle · controls" % move
	if _menu != Menu.NONE:
		title = "Choose a floor" if _menu == Menu.FLOORS else "Comfort · session only"
		if _menu == Menu.COMFORT and voice.status:
			title = voice.status
		hint = "R pinch · choose    L middle · close" if _hand else "Aim + trigger · choose    Y / B · close"
	elif _reading:
		title = "Reading · trigger to enlarge   B · leave"
		hint = "L · pan / click follow    R · zoom    L trigger · grant"
		if _hand:
			title = "Reading · right pinch to leave"
			hint = "L pinch · request drive    L middle · controls"
		if _desktop.terminal.can_dictate(reader.focused_key):
			title = "Drive ready · hold R middle to dictate" if _hand else "Drive ready · hold A to dictate"
			hint = "Release inserts only    R pinch · leave" if _hand else "Release inserts only    B · leave desk"
		elif _desktop.terminal.notice.visible:
			title = _desktop.terminal.notice.text.left(52)
		elif _desktop.terminal._owner:
			title = "Requesting drive permission…"
	elif _at_lift:
		title = "Right pinch · choose floor" if _hand else "Lift · trigger to choose floor"
	elif _desktop._people.has(_hover):
		title = _desktop._people[_hover].action.left(28) + (" · pinch to read" if _hand else " · trigger to read")
		if _hand:
			hint = "Hold R middle · talk    L middle · controls"
	elif _in_cab:
		title = "Hold left pinch · release to exit lift" if _hand else "Lift · push L forward or walk out"
	if _menu == Menu.NONE:
		if voice.mic_active:
			var mic := _desktop.terminal.mic if _reading else _desktop.gaze_voice.mic
			title = "MIC · %ds · %s" % [mic.remaining_seconds(), voice.recipient.left(22)]
			hint = "Release A · insert draft    B · cancel" if _reading else "Release A · review    B · cancel"
			if _hand:
				hint = "Release · insert draft    L middle · cancel" if _reading else "Release · review    L middle · cancel"
		elif voice.can_send:
			title = "Confirm · " + voice.recipient.left(23)
			hint = "Aim + trigger · submit    B · leave draft" if _reading else "Aim + trigger · send    B · discard"
			if _hand:
				hint = "R pinch · submit    L middle · leave draft" if _reading else "R pinch · send    L middle · discard"
		elif voice.status and (voice.can_cancel or Time.get_ticks_msec() < _message_until):
			title = voice.status.left(52)
			if voice.can_cancel:
				hint = "L middle · cancel" if _hand else ("B · cancel" if _reading else "X / B · stop reply")
	panel.status.text = title
	panel.hint.text = hint


func _hand_frame(delta: float) -> void:
	if _rig.left.tracked() or _rig.right.tracked():
		if _hand:
			cancel()
		return
	if not _hand and (_armed or panel.visible or travel.relocating):
		cancel()
	_left.sample(_rig, _rig.eye, delta)
	_right.sample(_rig, _rig.eye, delta)
	var ray := _right.ray
	if not ray and (not _left.ray or _reading or voice.can_cancel):
		if _hand:
			cancel()
		return
	_hand = true
	_pressed = ray != null and ray.pressed
	if travel.relocating or not _interact(delta, ray, _right.click, _left.middle_click):
		_hand_travel(delta)
	if _hand and _rig.focused:
		_present()


func _hand_travel(delta: float) -> void:
	_check_cab()
	var ray := _left.ray
	if not ray and not travel.relocating:
		travel.cancel_input()
		return
	var frame := Travel.InputFrame.new()
	if ray:
		if _in_cab:
			if _left.released:
				travel.request_relocation(_arrival)
		else:
			frame.aim_valid = true
			var up := Vector3.RIGHT if absf(ray.direction.y) > 0.99 else Vector3.UP
			frame.aim_pose = Transform3D(Basis.looking_at(ray.direction, up), ray.origin)
			if _left.held >= HandAim.HOLD:
				frame.move_stick.y = _left.push if travel.smooth_walk and not _session.reduced_motion else 1.0
	_travel(delta, frame)


func _check_cab() -> void:
	# The cab is outside Walk. Physical exit needs no origin adjustment.
	if _in_cab and travel._floor.ready() and travel._floor.on_floor(_desktop._feet()):
		_in_cab = false


func advance(delta: float) -> void:
	var offline := not _desktop._link_ready() or _session.link.host_state != "connected"
	if _offline != offline:
		_offline = offline
		cancel()
		return
	if not _rig.focused or not _rig.eye.is_current() or not get_viewport().use_xr or not _desktop.office_active():
		if _hand or panel.visible or _armed or _reading or travel.relocating:
			cancel()
		return
	if not _rig.input_active:
		_hand_frame(delta)
		return
	if _hand or _rig.right.secondary:
		cancel()
		return
	if not _armed and not travel.relocating:
		if not (_rig.left.neutral() and _rig.right.neutral()):
			return
		_armed = true
		_pressed = false
	_step(delta)
	if _rig.focused:
		_present()


func _interact(delta: float, ray: Reader.Aim, click: bool, menu: bool) -> bool:
	if menu:
		var opening := _menu == Menu.NONE and not (_hand and voice.can_cancel)
		var hands := _hand
		cancel()
		_hand = hands
		if opening:
			_open(Menu.COMFORT)
		return true
	if _menu != Menu.NONE:
		if ray:
			var item := panel.point(ray.origin, ray.direction)
			if click and item >= 0:
				_choose(Choice.EXIT if _offline else item)
		else:
			panel.clear_pointer()
		return true
	if _offline:
		return true
	_hover = reader.aim(null, ray) if _hand else reader.aim(ray)
	if _reading and not reader.validate():
		cancel()
		return true
	if ray and _speech(ray):
		return true
	_at_lift = ray != null and _desktop._lift_panel != null and _desktop.pointer.hit(ray.origin, ray.direction) == _desktop._lift_panel
	if click and _at_lift and not _reading:
		reader.beam.hide()
		travel.cancel_input()
		_page = 0
		_open(Menu.FLOORS)
		return true
	if _reading:
		if not _hand:
			_read(delta, click)
		elif click:
			cancel()
		elif _left.click:
			_message_until = 0
			reader.request_grant()
		return true
	if reader.focus_intent():
		travel.cancel_input()
		_reading = true
		_armed = false
		return true
	return false


func _step(delta: float) -> void:
	if not travel.relocating:
		var right := _rig.right
		var click := not _pressed and right.trigger >= 0.75
		_pressed = click or (_pressed and right.trigger > 0.15)
		var ray := Reader.Aim.new(right.global_position, -right.global_basis.z, _pressed, &"right")
		if _interact(delta, ray, click, _rig.left.secondary):
			return
		_check_cab()
		if _in_cab and _rig.left.stick.y >= Travel.ENGAGE:
			travel.request_relocation(_arrival)
		elif _rig.right.stick_click:
			_alert = _desktop.notice.next_target()
			_desktop._jump_to(_alert)
			if not travel.relocating:
				_alert = ""
				_armed = false
		elif maxf(_rig.left.grip, _rig.right.grip) >= 0.75:
			_armed = false
			_desktop._hop_lead(1 if _rig.right.grip > _rig.left.grip else -1)
	var frame := Travel.InputFrame.new()
	frame.aim_valid = true
	frame.aim_pose = _rig.left.global_transform
	frame.move_stick = _rig.left.stick
	frame.turn_stick = _rig.right.stick
	frame.back = _rig.right.secondary
	_travel(delta, frame)


func _travel(delta: float, frame: Travel.InputFrame) -> void:
	frame.tracking_valid = true
	frame.origin_pose = _rig.global_transform
	frame.reduced_motion = _session.reduced_motion
	travel.advance(delta, frame)
