extends "res://tests/case.gd"

const Card = preload("res://core/cards/confirm_card.gd")
const SessionState = preload("res://core/session.gd")

class Peer extends "res://core/link/link.gd":
	var frames: Array[Dictionary] = []
	func send(frame: Dictionary) -> void:
		frames.append(frame)


func test_explicit_send_only_and_no_retargeting_or_retry() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := SessionState.new()
	tree.root.add_child(session)
	var peer := Peer.new()
	session.link = peer
	peer.state = Peer.State.READY
	var row := {"label": "Ada", "machineId": "m", "terminalId": "t", "paneId": "p", "freshness": "live",
		"target": {"binding": "one"}, "capabilities": {"send": true, "dictate": true}}
	session.mirror.apply({"type": "world.snapshot", "rev": 1, "agents": {"a": row}, "machines": {"m": {"name": "Sky"}}})
	var eye := Camera3D.new()
	session.add_child(eye)
	var card := Card.new()
	eye.add_child(card)
	card.setup(session)
	session.focus("a")
	peer.frames.clear()
	var state := {"type": "card.state", "agent_key": "a", "reason": "", "voice": "Voice input isn't set up", "pending": false}
	card.receive(state)
	card.compose()
	card.editor.text = "First draft"
	card.refresh()
	check(not card.send_button.disabled and card.title.text.contains("Sky"), "typing works without speech")
	row.target = {"binding": "two"}
	session.mirror.changed.emit()
	card.confirm()
	check(card.editor.text == "First draft" and not card.editor.editable and peer.frames.is_empty(), "changed session: copy only")
	card.discard()
	check(card.editor.text.is_empty() and not card.editor.has_undo(), "no retained draft")
	card.compose()
	card.editor.text = "Edited exactly."
	card.refresh()
	card.confirm()
	card.confirm()
	check(peer.frames.size() == 1 and str(peer.frames[0].target_binding) == "two" and str(peer.frames[0].text) == "Edited exactly.", "one targeted confirmation")
	peer.state = Peer.State.RECONNECTING
	card.confirm()
	check(card.notice.text == "Outcome unknown, look at the terminal" and peer.frames.size() == 1, "lost receipt")
	card.discard()
	peer.state = Peer.State.READY
	state = state.merged({"pending": true, "question": "Which star?", "options": ["Sun"], "reason": "Answer in Ovis"}, true)
	card.receive(state)
	check(card.editor.text.contains("Which star?") and card.editor.text.contains("Sun") and not card.editor.editable and card.send_button.disabled, "read-only prompt")
	session.focus("")
	check(not card.visible and card.editor.text.is_empty(), "private on close")
	session.free()
