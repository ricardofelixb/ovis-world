extends RefCounted

const Link = preload("res://core/link/link.gd")
const Desktop = preload("res://core/interaction/desktop.gd")
const Loader = preload("res://core/world_loader.gd")
const SessionState = preload("res://core/session.gd")
const START := Vector3(0, 1.65, 5.1)
const STEP := 1.0 / 60
const FPS := 30
const LEAVE := 10 * FPS

# The shot process never starts a companion. Only this fixture supplies a host.
class Host extends "res://core/link/link.gd":
	var display: Link
	var focus: Array = []

	func send(frame: Dictionary) -> void:
		if frame.type != "focus.set":
			return
		focus.append(frame.agent_key)
		if frame.agent_key != null:
			display.receive({"v": 1, "type": "desk.terminal.status", "agent_key": frame.agent_key,
				"message": "Atlas    /    Reading Room\n\nWaiting for your decision"})


var _desktop := Desktop.new()
var _host := Host.new()
var _loader := Loader.new()
var _view: SubViewport
var _ticks := 0
var _elapsed := 0.0


func prepare(view: SubViewport, session: SessionState, shot: Dictionary) -> Camera3D:
	_view = view
	_host.display = session.link
	session.link = _host
	session.mirror = _host.mirror
	session.reduced_motion = false
	session.comfort.values.fov = 80
	session.comfort.values.captions = shot.get("clip") == "arrival"
	seed(41)
	view.add_child(_loader)
	_loader.switch_to(&"meridian")
	var room := _loader.world
	var binder: Node = _loader.get("binder")
	if not room or not binder:
		return null
	var board: Node = binder.get("board")
	var card := CanvasLayer.new()
	card.hide()
	view.add_child(card)
	room.add_child(_desktop)
	_desktop.setup(room, _loader.user, card, board)
	_desktop.set_physics_process(false)
	room.get_node("Atmosphere").call("capture", shot.time, StringName(str(shot.weather)), true)
	session.graphics.select(str(shot.preset))
	session.graphics.apply(view, view.find_world_3d().environment)
	if shot.get("clip", "") != "arrival":
		for tick in 180:
			_arrival()
		assert(_desktop.walk.eye.global_position.is_equal_approx(START))
	return _desktop.walk.eye


func _arrival() -> void:
	match _ticks:
		15: _host.receive({"v":1, "type":"welcome", "major":1, "protocol":"ovis-world-ipc"})
		38: _host.receive({"v":1, "type":"link.state", "state":"connected"})
		58:
			_host.receive({"v":1, "type":"world.snapshot", "rev":1, "machines":{}, "agents":{
				"fixture:desk":{"key":"fixture:desk", "label":"Atlas", "attention":"blocked", "needsYou":true}}})
	_desktop.advance(STEP)
	_ticks += 1


# Rank visible cues, not a hard-coded desk position. Feed the strongest one
# through the same screen-space click, navigation and focus path as the user.
func approach() -> void:
	var eye := _desktop.walk.eye
	var best := 0.0
	var point := Vector2.ZERO
	for slot: Node3D in _loader.world.find_children("desk_slot_*", "Node3D", true, false):
		var flag := slot.get_node_or_null("HeroDesk/flag") as Node3D
		var lamp := slot.get_node_or_null("HeroDesk/lamp/Bulb") as SpotLight3D
		if not flag or not lamp or not is_zero_approx(flag.rotation.z):
			continue
		if not eye.is_position_in_frustum(flag.global_position) or not eye.is_position_in_frustum(lamp.global_position):
			continue
		var score := lamp.light_energy / eye.global_position.distance_squared_to(flag.global_position)
		if score > best:
			best = score
			point = eye.unproject_position(flag.global_position)
	assert(best > 0, "no visible raised flag and lit lamp")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = point
	for down: bool in [true, false]:
		click.pressed = down
		_view.push_input(click, true)
	assert(_desktop.walk.moving, "salient cue not reachable")


func advance() -> void:
	if _desktop.walk.moving:
		_elapsed += STEP
	_desktop.advance(STEP)


func frame(clip: String, index: int) -> void:
	if clip == "approach" and index == 0:
		approach()
	for step in 2:
		if clip == "arrival":
			_arrival()
		else:
			advance()
	if index == LEAVE:
		assert(_elapsed <= 10, "did not reach the blocked desk within 10 seconds")
		assert(_desktop.walk.seated and is_equal_approx(_desktop.walk.eye.global_position.y, 1.2))
		assert(_host.focus == ["fixture:desk"])
		print("Lift → raised flag → seated after approach of ", _elapsed, " s")
		var back := InputEventKey.new()
		back.keycode = KEY_ESCAPE
		back.pressed = true
		_view.push_input(back, true)
	if index == LEAVE + FPS - 1:
		assert(_desktop.walk.standing and _host.focus == ["fixture:desk", null])
