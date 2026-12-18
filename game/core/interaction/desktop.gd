extends Node3D

const SessionState = preload("res://core/session.gd")
const AudioDirector = preload("res://core/audio/audio_director.gd")
const Target = preload("interactable.gd")
const Pointer = preload("pointer.gd")
const Board = preload("res://core/presentation/operations_board.gd")
var pointer := Pointer.new()
var walk := preload("walk.gd").new()
var lift := preload("res://core/arrival/lift.gd").new()
var feedback := preload("feedback.gd").new()
var audio: AudioDirector
const ConfirmCard = preload("res://core/cards/confirm_card.gd")
var confirm_card: ConfirmCard
const ReplyCard = preload("res://core/cards/reply_card.gd")
var caption: ReplyCard
var _card: CanvasLayer
var _board: Board
var _desk: Target
var _rows: Target
var _panel: Target
var _seat: Camera3D
var _goal: Target
var _aim: Target
var _playing := false
var _drag := false
var _turned := false
@onready var _session := get_node("/root/Session") as SessionState
@onready var _prefs := _session.comfort


func setup(room: Node3D, user: Node3D, settings: CanvasLayer, board: Board) -> void:
	_card = settings
	_board = board
	add_child(walk)
	walk.setup(user, user.get_child(0) as Camera3D)
	walk.eye.make_current()
	walk.arrived.connect(_arrived)
	walk.duck_changed.connect(_prefs.mix)
	walk.footstep.connect(feedback.play)
	_prefs.changed.connect(_apply)
	_apply()
	add_child(feedback)
	feedback.setup(_prefs)
	add_child(lift)
	var sky := room.get_node_or_null("Atmosphere")
	if sky:
		audio = AudioDirector.new()
		audio.name = "AudioDirector"
		add_child(audio)
		var weather: AudioDirector.Weather = sky.get("weather")
		var clock: AudioDirector.TimeOfDay = sky.get("clock")
		audio.mount(room, weather, clock)
		audio.bind_events(_session, board, feedback.caption)
		lift.opened.connect(audio.lift_opened)
	lift.start(room, user, walk.eye, _session.link)
	var hero := room.find_child("HeroDesk", true, false) as Node3D
	if hero:
		_seat = hero.get_node("focus_camera") as Camera3D
		confirm_card = ConfirmCard.new()
		walk.eye.add_child(confirm_card)
		confirm_card.setup(_session)
		caption = ReplyCard.new()
		walk.eye.add_child(caption)
		caption.setup(_session, hero.get_node("seat_mascot") as Node3D)
		caption.conversation.connect(func(active: bool) -> void: walk.conversation(_seat, active))
		confirm_card.sent.connect(caption.accept)
		confirm_card.input_started.connect(caption.interrupt)
		confirm_card.mic.tick.connect(feedback.play.bind("click"))
		_desk = _target(hero.global_position + Vector3(0, 0.8, 0.2), Vector3(2.2, 1.6, 1.6), hero.global_position + Vector3.BACK * 1.5)
		_desk.highlight(hero, hero.get_node_or_null("nameplate") as Node3D)
	_rows = _target(Vector3(0, 1.325, -3.17), Vector3(2.3, 1.3, 0.1), Vector3(0, 0, -1.55))
	_board.accepts_input = _board_input
	_rows.highlight(_board)
	var sign := Label3D.new()
	add_child(sign)
	sign.text = "S E T T I N G S"
	sign.modulate = Color("ffda92")
	sign.pixel_size = 0.0011
	sign.global_rotation.y = PI
	sign.global_position = Vector3(-1.7, 1.46, 5.32)
	_panel = _target(sign.global_position, Vector3(0.64, 0.52, 0.16), Vector3(-0.86, 0, 4.25))
	_panel.hovered.connect(func() -> void: sign.modulate = Color.WHITE)
	_panel.unhovered.connect(func() -> void: sign.modulate = Color("ffda92"))


func _target(center: Vector3, size: Vector3, approach: Vector3) -> Target:
	var target := Target.new(center, size)
	target.approach = approach
	target.activated.connect(_activate)
	target.hovered.connect(feedback.hover)
	pointer.targets.append(target)
	return target


func _apply() -> void:
	walk.fov = _prefs.number("fov")
	_prefs.mix(walk.duck_db)
	if _card.visible:
		_playing = true


func _exit_tree() -> void:
	if is_instance_valid(confirm_card):
		confirm_card.queue_free()
		caption.queue_free()
	if walk.body:
		walk.leave()
		walk.eye.transform = Transform3D(Basis.IDENTITY, walk.STAND)
		walk.eye.fov = 75


func _physics_process(delta: float) -> void:
	advance(delta)


func advance(delta: float) -> void:
	if not lift.done:
		lift.advance(delta)
		return
	if _card.visible:
		_drag = false
		return
	if confirm_card and confirm_card.expanded:
		walk.step(delta, Vector2.ZERO)
		return
	var stick := Input.get_vector("left", "right", "forward", "back")
	var look := Input.get_vector("look_left", "look_right", "look_up", "look_down")
	if pointer.active == _rows:
		look.y = 0
	if stick != Vector2.ZERO:
		_cancel()
	if look != Vector2.ZERO:
		_look(look * delta * 1.75)
		pointer.select(pointer.hit(walk.eye.global_position, Pointer.GamepadPointer.ray(walk.eye)))
	if _aim and not walk.seated:
		var offset := _aim.bounds.get_center() - walk.eye.global_position
		var yaw := atan2(-offset.x, -offset.z)
		var pitch := atan2(offset.y, Vector2(offset.x, offset.z).length())
		var amount := 1.0 if _session.reduced_motion else 1 - exp(-6 * delta)
		var eye := walk.eye
		eye.rotation.y = lerp_angle(eye.rotation.y, yaw, amount)
		eye.rotation.x = lerpf(eye.rotation.x, pitch, amount)
	if _playing and walk.standing:
		walk.eye.fov = move_toward(walk.eye.fov, walk.fov, 100.0 if _session.reduced_motion else 30 * delta)
	walk.step(delta, stick)


func _look(amount: Vector2) -> void:
	_playing = true
	_aim = null
	walk.look(amount)


func _cancel() -> void:
	_playing = true
	_aim = null
	_goal = null
	pointer.focus(null)
	walk.leave()


func _go(point: Vector3, target: Target = null) -> void:
	_cancel()
	if not walk.go(point):
		feedback.caption("No clear path")
		if target:
			pointer.select(null)
			get_tree().create_timer(0.18).timeout.connect(pointer.select.bind(target))
		return
	_goal = target
	_aim = target


# Only the board knows where its individual flaps and page buttons are.
# Keyboard activation and traversal already run through the desktop actions.
func _board_input(event: InputEvent) -> bool:
	return not _card.visible and pointer.active == _rows and (
		event.is_action("point") or event.is_action("ui_page_up") or event.is_action("ui_page_down"))


func _activate() -> void:
	feedback.play("click")
	if pointer.active == _rows and pointer.current == _rows:
		_board.activate()
		return
	_go(pointer.current.approach, pointer.current)


func _arrived() -> void:
	if not _goal:
		return
	pointer.select(_goal)
	if _goal == _panel:
		_card.show()
	else:
		pointer.focus(_goal)
		if _goal == _desk:
			_aim = null
			walk.sit(_seat, _session.desk_agent_key)
	_goal = null


func _point(pos: Vector2, click: bool) -> void:
	var eye := walk.eye
	var ray := Pointer.MousePointer.ray(eye, pos)
	pointer.select(pointer.hit(eye.global_position, ray))
	if not click:
		return
	if pointer.current == _rows and pointer.active == _rows:
		return # OperationsBoard handles its own row and page hit testing.
	if pointer.current:
		pointer.activate()
	elif ray.y < -0.001:
		_go(eye.global_position - ray * (eye.global_position.y / ray.y))


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_IN and walk.seated and _session.focused_agent_key.is_empty():
		feedback.caption("Enter to resume terminal")


func _input(event: InputEvent) -> void:
	if _card.visible:
		_drag = false
		return
	if _handle(event):
		get_viewport().set_input_as_handled()


func _handle(event: InputEvent) -> bool:
	if walk.seated and caption and caption.handle(event):
		return true
	if walk.seated and confirm_card and confirm_card.handle(event):
		return true
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out") or event.is_action_pressed("settings"):
		if not pointer.active and not walk.moving or event.is_action_pressed("settings"):
			_card.show()
		else:
			_cancel()
			walk.stop()
		return true
	if not lift.done:
		return true
	if event.is_action("drag"):
		if not _drag and not event.is_pressed():
			return true # Settings already handled the press.
		_drag = event.is_pressed()
		if _drag:
			_turned = false
		elif not _turned:
			if pointer.active or walk.moving:
				_cancel()
				walk.stop()
			else:
				_card.show()
		return true
	if event is InputEventMouseMotion:
		var mouse := event as InputEventMouseMotion
		if _drag:
			_turned = true
			var relative := mouse.screen_relative
			if _prefs.enabled("invert_y"):
				relative.y *= -1
			_look(relative * _prefs.number("sensitivity") * 0.000025)
		elif not walk.seated:
			_point(mouse.position, false)
		return true
	if event.is_action_pressed("next_target") or event.is_action_pressed("previous_target"):
		_cancel()
		walk.stop()
		var reverse := event.is_action_pressed("previous_target") or (event is InputEventKey and (event as InputEventKey).shift_pressed)
		pointer.cycle(-1 if reverse else 1)
		_aim = pointer.current
		return true
	if event.is_action_pressed("activate"):
		if walk.seated:
			# Only an explicit action may restore observation after application blur.
			if _session.focused_agent_key.is_empty() and _session.mirror.agents.has(_session.desk_agent_key):
				_session.focus(_session.desk_agent_key)
		else:
			if not pointer.current:
				pointer.select(pointer.hit(walk.eye.global_position, Pointer.GamepadPointer.ray(walk.eye)))
			pointer.activate()
		return true
	if event.is_action_pressed("point"):
		if walk.seated:
			return true
		_point((event as InputEventMouseButton).position, true)
		return not (pointer.current == _rows and pointer.active == _rows)
	if event.is_action_pressed("ui_down", true) or event.is_action_pressed("ui_up", true):
		if pointer.active == _rows:
			_board.move(1 if event.is_action_pressed("ui_down", true) else -1)
		return true
	return event.is_action("ui_accept") or (pointer.active != _rows and (event.is_action("ui_page_up") or event.is_action("ui_page_down")))
