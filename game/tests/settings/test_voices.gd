extends "res://tests/case.gd"

const Comfort = preload("res://core/settings/comfort.gd")
const GraphicsCard = preload("res://core/settings/graphics_card.gd")
const SessionState = preload("res://core/session.gd")
const Peer = preload("res://tests/cards/test_desk.gd").Peer
const TOTAL := 361099135

var peer := Peer.new()
var view := SubViewport.new()
var card: GraphicsCard
var session := (Engine.get_main_loop() as SceneTree).root.get_node("Session") as SessionState
var _saved_link := session.link
var _saved_comfort := session.comfort
var _path := "user://voices-%d.cfg" % Time.get_ticks_usec()


func _open(status := {}) -> void:
	session.comfort = Comfort.new(_path)
	session.link = peer
	peer.state = Peer.State.READY
	view.size = Vector2i(1280, 720)
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	card = GraphicsCard.new()
	if not status.is_empty():
		_status(status)
	view.add_child(card)
	card._voices_fold.button_pressed = true


func _status(fields: Dictionary) -> void:
	peer.receive({"v":1, "type":"voices.status", "state":"absent", "received":0, "total":TOTAL}.merged(fields, true))


func _close() -> void:
	view.free()
	session.link = _saved_link
	session.comfort = _saved_comfort
	if FileAccess.file_exists(_path):
		DirAccess.remove_absolute(_path)


func _press(button: Button) -> void:
	check(button.is_visible_in_tree() and not button.disabled, "can press " + button.text)
	button.grab_focus()
	button.pressed.emit()


# Two presses this far apart are never one double click.
func _wait() -> void:
	card._voice_pressed -= 1000


func _sent() -> Array:
	return peer.frames.map(func(frame: Dictionary) -> String: return frame.type)


func _focused() -> Control:
	return view.gui_get_focus_owner()


# Every control that Down can reach from the section's title.
func _reachable() -> Array[Control]:
	var found: Array[Control] = []
	var next: Control = card._voices_fold
	while next and next not in found:
		found.append(next)
		next = next.find_valid_focus_neighbor(SIDE_BOTTOM)
	return found


func test_section_needs_no_machine_and_asks_before_downloading() -> void:
	_open()
	check(session.mirror.machines.is_empty() and card._voices_fold.is_visible_in_tree(), "Voices shows without any machine")
	check(not card._voice_action.visible and not card._voice_library.visible, "nothing to press before the companion answers")
	_status({})
	check(card._voice_action.text == "Turn on voices · 361 MB" and "this PC" in card._voice_note.text, "offers the download with its size")
	check(not card._voice_library.is_visible_in_tree() and not card._voice_progress.visible, "volume and favorites wait for the voices")
	check(card._voice_action in _reachable(), "the keyboard and gamepad reach Turn on voices")
	card.hide()
	card.show()
	card._voices_fold.button_pressed = true
	card._comfort.favorite("vera", true)
	check(peer.frames.is_empty(), "opening Settings downloads nothing")
	_press(card._voice_action)
	_status({"state":"installing"})
	card._voice_action.pressed.emit()
	check(_sent() == ["voices.install"], "one click starts one download, and a double click doesn't cancel it")
	peer.state = Peer.State.RECONNECTING
	check(not card._voice_action.visible and card._voice_note.text == "Reconnecting", "a lost companion leaves nothing to press")
	check(_focused() == card._voices_fold, "focus moves to the section's title")
	_close()


func test_progress_cancel_and_reopening() -> void:
	_open({})
	_status({})
	_press(card._voice_action)
	_status({"state":"installing", "received":124000000})
	check(card._voice_progress.visible and is_equal_approx(card._voice_progress.ratio, 124000000.0 / TOTAL), "the bar shows how much arrived")
	check("124 of 361 MB" in card._voice_note.text and card._voice_action.text == "Cancel", "progress names the amounts and offers Cancel")
	check(_focused() == card._voice_action and card._voice_action in _reachable(), "focus stays on the button")
	card.hide()
	_status({"state":"installing", "received":200000000})
	check(_sent() == ["voices.install"], "closing Settings doesn't cancel")
	card.show()
	card._voices_fold.button_pressed = true
	check("200 of 361 MB" in card._voice_note.text and card._voice_action.text == "Cancel", "reopening shows the current progress")
	_wait()
	_press(card._voice_action)
	check(_sent() == ["voices.install", "voices.cancel"], "Cancel ends the download")
	_status({})
	card._voice_action.pressed.emit()
	check(_sent().size() == 2 and _focused() == card._voice_action, "a double click on Cancel doesn't start again")
	_wait()
	_press(card._voice_action)
	check(_sent().back() == "voices.install", "voices can be turned on after a cancel")
	_close()


func test_each_failure_has_a_message_and_a_retry() -> void:
	_open({})
	var seen: Array[String] = []
	for error: String in ["network", "checksum", "disk-full", "failed"]:
		_status({"state":"installing"})
		_status({"error":error})
		check(card._voice_action.text == "Try again" and not card._voice_progress.visible, error + " can be retried")
		check(card._voice_note.text not in seen and error not in card._voice_note.text, error + " has its own plain message")
		seen.append(card._voice_note.text)
	_wait()
	_press(card._voice_action)
	check(_sent() == ["voices.install"], "Try again starts the download")
	_status({"state":"installing"})
	_status({"state":"unsupported"})
	check(not card._voice_action.visible and "can't run" in card._voice_note.text, "an unsupported PC gets no retry")
	check(_focused() == card._voices_fold, "focus isn't lost with the button")
	_close()


func test_finishing_plays_the_first_favorite_only_in_the_open_section() -> void:
	_open({"state":"installed"})
	check(card._voice_library.is_visible_in_tree() and not card._voice_action.visible and not card._voice_note.visible, "installed shows the voices")
	check(peer.frames.is_empty(), "voices that were already there play nothing")
	for closed: String in ["", "collapsed", "hidden"]:
		_status({"state":"installing"})
		_wait()
		card._voice_action.grab_focus()
		if closed == "collapsed":
			card._voices_fold.button_pressed = false
		elif closed == "hidden":
			card.hide()
		peer.frames.clear()
		_status({"state":"installed"})
		if closed.is_empty():
			check(_sent() == ["speech.preview"] and peer.frames[0].voice == "george", "one sample of the first favorite plays")
			check(_focused() == card._previews.george, "focus moves to that sample")
			_status({"state":"installed", "dictation_missing":"local"})
			check(_sent() == ["speech.preview"], "it plays once")
			card._preview.cancel()
		else:
			check(peer.frames.is_empty(), "nothing plays while " + closed)
			card.show()
			card._voices_fold.button_pressed = true
			check(peer.frames.is_empty(), "nor when it opens again")
	_close()


func test_remove_asks_once() -> void:
	_open({"state":"installed"})
	check(card._voice_remove in _reachable(), "the keyboard and gamepad reach Remove voices")
	_press(card._voice_remove)
	check(card._voice_confirm.visible and not card._voice_remove.visible and _focused() == card._voice_keep, "asks, with the safe answer focused")
	card._voice_delete.pressed.emit()
	check(peer.frames.is_empty(), "a double click doesn't confirm")
	check(card._voice_keep in _reachable() and card._voice_keep.find_valid_focus_neighbor(SIDE_RIGHT) == card._voice_delete, "both answers are reachable")
	_wait()
	_press(card._voice_keep)
	check(peer.frames.is_empty() and _focused() == card._voice_remove, "keeping them returns to the button")
	_press(card._voice_remove)
	card.hide()
	card.show()
	card._voices_fold.button_pressed = true
	check(not card._voice_confirm.visible and card._voice_remove.visible, "closing Settings forgets the question")
	card._previews.george.pressed.emit()
	_press(card._voice_remove)
	_wait()
	peer.frames.clear()
	_press(card._voice_delete)
	check(_sent() == ["speech.stop", "voices.remove"] and card._voice_delete.disabled, "removing stops the sample and asks the companion once")
	_status({"state":"installed", "error":"remove-failed"})
	check("Couldn't" in card._voice_remove_note.text and card._voice_remove_note.visible and _focused() == card._voice_remove, "a failed removal says so")
	_wait()
	_press(card._voice_remove)
	_wait()
	_press(card._voice_delete)
	_status({})
	check(card._voice_action.text.begins_with("Turn on voices") and _focused() == card._voice_action, "removed voices can be turned on again")
	_close()


func test_talk_and_replay_rows_always_show() -> void:
	_open({})
	card._groups[0].button_pressed = true
	for state: String in ["absent", "installing", "installed", "unsupported"]:
		_status({"state":state})
		check(card._bindings.talk.is_visible_in_tree() and card._bindings.replay.is_visible_in_tree(), "V and R show while " + state)
	_close()
