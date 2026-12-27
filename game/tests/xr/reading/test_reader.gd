extends "res://tests/case.gd"

const Office = preload("res://tests/interaction/test_office_overview.gd")
const Reader = preload("res://xr/reading/reader.gd")
const Target = preload("res://core/interaction/interactable.gd")

var office: Office
var reader: Reader
var eye: Camera3D


func _start() -> void:
	office = Office.new()
	office._office()
	# The fixture replaces the autoload's link with a recording peer.
	office.peer.received.connect(office.session._terminal_frame)
	office.peer.state_changed.connect(office.session._link_changed)
	eye = Camera3D.new()
	office.loader.world.add_child(eye)
	reader = Reader.new()
	office.loader.world.add_child(reader)
	reader.setup(office.session, office.loader.binder, eye, office.controls.pointer, office.controls.terminal)
	office.peer.frames.clear()


func _point(key: String) -> Reader.Aim:
	var target := office.controls._people[key]
	var center := target.bounds.get_center()
	eye.global_position = center + target.desk.global_basis.z * 1.5 + Vector3.UP * 0.3
	eye.look_at(center)
	var origin := eye.global_position + eye.global_basis.x * 0.2
	return Reader.Aim.new(origin, origin.direction_to(center))


func _events() -> Array:
	var events := []
	for frame in office.peer.frames:
		if frame.type == "focus.set":
			events.append(frame.agent_key)
		elif str(frame.type).begins_with("terminal."):
			events.append(frame.type)
	return events


func test_only_the_neutral_then_pressed_source_can_select_a_live_target() -> void:
	_start()
	var controller := _point("a")
	var hand := Reader.Aim.new(controller.origin, controller.direction, true)
	controller.pressed = true
	check(reader.aim(controller, hand) == "a" and not reader.focus_intent(), "ignore held trigger on acquisition")
	controller.pressed = false
	reader.aim(controller, hand)
	check(not reader.focus_intent(), "a pinch cannot steal a tracked controller")
	controller.pressed = true
	reader.aim(controller, hand)
	check(reader.focus_intent() and not reader.focus_intent(), "one trigger edge")
	reader.release()
	reader.aim(null, hand)
	check(not reader.focus_intent(), "switching to an already pinched hand is neutral-gated")
	hand.pressed = false
	reader.aim(null, hand)
	hand.pressed = true
	reader.aim(null, hand)
	check(reader.focus_intent(), "fresh pinch selects")
	reader.release()
	check(_events() == ["a", null, "a", null], "watch and depart only, no input or Escape: %s" % [_events()])
	office._teardown()
