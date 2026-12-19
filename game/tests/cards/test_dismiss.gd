extends "res://tests/case.gd"

const DismissCard = preload("res://core/interaction/dismiss_card.gd")
const Desk = preload("res://core/terminal/desk_input.gd")
const Feedback = preload("res://core/interaction/feedback.gd")
const SessionState = preload("res://core/session.gd")

class Peer extends "res://core/link/link.gd":
	var frames: Array[Dictionary] = []
	func send(frame: Dictionary) -> void:
		frames.append(frame)


func _lead(extra := {}) -> Dictionary:
	return {
		"key":"conv:sky:a", "machineId":"sky", "workspaceId":"w1", "paneId":"p1",
		"terminalId":"term-p1", "agentKind":"codex", "label":"Atlas",
		"attention":"idle", "freshness":"live", "target":{"binding":"b1"}, "helpers":[],
	}.merged(extra, true)


func _setup_card(agents: Dictionary, machines := {"sky":{"id":"sky", "state":"connected", "freshness":"live", "drive":true}}) -> Dictionary:
	var tree := Engine.get_main_loop() as SceneTree
	var session := SessionState.new()
	var peer := Peer.new()
	peer.mirror = session.mirror
	peer.state = Peer.State.READY
	peer.host_state = "connected"
	session.link = peer
	tree.root.add_child(session)
	session.mirror.apply({"type":"world.snapshot", "rev":1, "agents":agents, "machines":machines})
	var card := DismissCard.new()
	session.add_child(card)
	card.setup(session, null)
	return {"session":session, "peer":peer, "card":card}


func _find_button(root: Node, text: String) -> Button:
	for b: Button in root.find_children("*", "Button", true, false):
		if b.text == text:
			return b
	return null


func _visible_labels(root: Node) -> Array[String]:
	var out: Array[String] = []
	for l: Label in root.find_children("*", "Label", true, false):
		if l.is_visible_in_tree() and not l.text.is_empty():
			out.append(l.text)
	return out


func test_dismiss_card_eligibility_warnings_and_escape_cancel() -> void:
	var ctx := _setup_card({
		"conv:sky:idle":_lead({"key":"conv:sky:idle", "label":"IdleLead", "attention":"idle"}),
		"conv:sky:work":_lead({"key":"conv:sky:work", "label":"WorkLead", "paneId":"p2", "terminalId":"term-p2", "attention":"working"}),
		"conv:sky:one":_lead({"key":"conv:sky:one", "label":"OneHelper", "paneId":"p3", "terminalId":"term-p3", "attention":"idle", "helpers":["conv:sky:h1"]}),
		"conv:sky:h1":_lead({"key":"conv:sky:h1", "label":"Scout", "paneId":"ph1", "terminalId":"term-ph1", "helper":true, "parentKey":"conv:sky:one", "attention":"working"}),
		"conv:sky:both":_lead({"key":"conv:sky:both", "label":"BusyLead", "paneId":"p4", "terminalId":"term-p4", "attention":"working", "helpers":["conv:sky:h2", "conv:sky:h3"]}),
		"conv:sky:h2":_lead({"key":"conv:sky:h2", "paneId":"ph2", "terminalId":"term-ph2", "helper":true, "parentKey":"conv:sky:both"}),
		"conv:sky:h3":_lead({"key":"conv:sky:h3", "paneId":"ph3", "terminalId":"term-ph3", "helper":true, "parentKey":"conv:sky:both"}),
		"conv:sky:away":_lead({"key":"conv:sky:away", "paneId":"p5", "terminalId":"term-p5", "freshness":"away"}),
	})
	var session: SessionState = ctx.session
	var peer: Peer = ctx.peer
	var card: DismissCard = ctx.card

	# Helpers and away agents cannot be opened.
	card.open("conv:sky:h1")
	check(not card.visible, "helper cannot be dismissed")
	card.open("conv:sky:away")
	check(not card.visible, "away agent cannot be dismissed")

	# Idle lead with no helpers shows title only (no warning line).
	card.open("conv:sky:idle")
	check(card.visible, "live lead opens card")
	var idle_labels := _visible_labels(card)
	check(idle_labels.has("Dismiss IdleLead?"), "shows agent title: %s" % [idle_labels])
	check(not idle_labels.any(func(t: String) -> bool: return "working" in t.to_lower() or "helper" in t.to_lower()),
		"no warning line when idle and solo")

	# Escape cancels without sending any frame.
	var esc := InputEventKey.new()
	esc.pressed = true
	esc.keycode = KEY_ESCAPE
	card._input(esc)
	check(not card.visible and peer.frames.is_empty(), "Escape closes card without sending IPC")

	# Working only -> "Still working".
	card.open("conv:sky:work")
	check(_visible_labels(card).has("Still working"), "working lead shows Still working")
	card.close()

	# 1 active helper only -> "1 active helper".
	card.open("conv:sky:one")
	check(_visible_labels(card).has("1 active helper"), "solo helper shows 1 active helper")
	card.close()

	# Working + 2 active helpers -> "Still working · 2 active helpers".
	card.open("conv:sky:both")
	check(_visible_labels(card).has("Still working · 2 active helpers"), "working + 2 helpers shows combined warning")
	card.close()

	# Read-only machine rejects open.
	session.mirror.machines.sky.drive = false
	card.open("conv:sky:idle")
	check(not card.visible, "read-only machine cannot dismiss")
	session.free()


func test_dismiss_card_confirm_receipt_errors_and_revalidation() -> void:
	var ctx := _setup_card({"conv:sky:a":_lead()})
	var session: SessionState = ctx.session
	var peer: Peer = ctx.peer
	var card: DismissCard = ctx.card
	var closed_keys: Array[String] = []
	card.dismissed.connect(func(key: String) -> void: closed_keys.append(key))

	# Confirm sends agent.dismiss, disables buttons, shows Dismissing…, waits through world removal, emits dismissed on closed.
	card.open("conv:sky:a")
	var dismiss_btn := _find_button(card, "Dismiss")
	var cancel_btn := _find_button(card, "Cancel")
	check(dismiss_btn != null and cancel_btn != null and not dismiss_btn.disabled and not cancel_btn.disabled, "buttons ready")
	dismiss_btn.pressed.emit()
	check(peer.frames.size() == 1 and str(peer.frames[0].type) == "agent.dismiss", "sends agent.dismiss")
	var req := peer.frames[0]
	check(str(req.v) == "1" and str(req.agent_key) == "conv:sky:a" and str(req.machine_id) == "sky"
		and str(req.pane_id) == "p1" and str(req.terminal_id) == "term-p1" and not str(req.id).is_empty(),
		"request carries full occupant identity and id")
	check(dismiss_btn.disabled and cancel_btn.disabled, "buttons disabled while in flight")
	check(_visible_labels(card).has("Dismissing…"), "shows Dismissing… while in flight")

	# Duplicate confirm while in flight does nothing.
	dismiss_btn.pressed.emit()
	check(peer.frames.size() == 1, "single-flight ignores duplicate confirm")

	# World patch removing agent while awaiting receipt must NOT close prematurely.
	session.mirror.apply({"type":"world.patch", "baseRev":1, "rev":2,
		"ops":[{"op":"remove", "collection":"agents", "key":"conv:sky:a"}]})
	check(card.visible, "stays open waiting for in-flight receipt even after world patch removes agent")

	# Unrelated ID result is ignored.
	peer.receive({"v":1, "type":"agent.dismiss.result", "id":"other-id", "status":"closed"})
	check(card.visible and closed_keys.is_empty(), "ignores mismatched result ID")

	# Matching closed result emits dismissed and closes card.
	peer.receive({"v":1, "type":"agent.dismiss.result", "id":req.id, "status":"closed"})
	check(not card.visible and closed_keys == ["conv:sky:a"], "closed emits dismissed and closes")

	# Error statuses keep card open with exact message, re-enable Cancel, keep Dismiss disabled (no retry).
	var expected_messages := {
		"denied":"Permission denied",
		"unavailable":"Agent is no longer there",
		"unknown":"Could not confirm close — check Ovis",
		"failed":"Could not close agent",
	}
	var prev_id := str(req.id)
	for status: String in expected_messages:
		session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1,
			"agents":{"conv:sky:a":_lead()},
			"machines":{"sky":{"id":"sky", "state":"connected", "freshness":"live", "drive":true}}})
		card.open("conv:sky:a")
		dismiss_btn.pressed.emit()
		var sent_id := str(peer.frames[-1].id)
		check(sent_id != prev_id, "fresh unique request ID for " + status)
		prev_id = sent_id
		peer.receive({"v":1, "type":"agent.dismiss.result", "id":sent_id, "status":status})
		check(card.visible, "error keeps card open for " + status)
		check(_visible_labels(card).has(expected_messages[status]), "shows message for " + status)
		check(not cancel_btn.disabled and dismiss_btn.disabled, "re-enables Cancel and blocks retry for " + status)
		cancel_btn.pressed.emit()
		check(not card.visible, "Cancel closes error card for " + status)

	# Revalidation closes card on identity change, helper promotion, disappearance, or drive/link loss.
	for mutation: String in ["terminal", "pane", "kind", "binding", "helper", "gone", "drive", "link"]:
		session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1,
			"agents":{"conv:sky:a":_lead()},
			"machines":{"sky":{"id":"sky", "state":"connected", "freshness":"live", "drive":true}}})
		peer.state = Peer.State.READY
		peer.host_state = "connected"
		card.open("conv:sky:a")
		check(card.visible, "open before " + mutation)
		match mutation:
			"terminal": session.mirror.agents["conv:sky:a"].terminalId = "term-new"
			"pane": session.mirror.agents["conv:sky:a"].paneId = "p-new"
			"kind": session.mirror.agents["conv:sky:a"].agentKind = "claude"
			"binding": session.mirror.agents["conv:sky:a"].target = {"binding":"b-new"}
			"helper": session.mirror.agents["conv:sky:a"].helper = true
			"gone": session.mirror.agents.erase("conv:sky:a")
			"drive": session.mirror.machines.sky.drive = false
			"link": peer.state = Peer.State.RECONNECTING
		if mutation != "link":
			session.mirror.changed.emit()
		check(not card.visible, "revalidate closes card on " + mutation)
	session.free()


func test_seated_panel_dismiss_icon_hover_click_and_visibility() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := SessionState.new()
	var peer := Peer.new()
	peer.mirror = session.mirror
	peer.state = Peer.State.READY
	peer.host_state = "connected"
	session.link = peer
	tree.root.add_child(session)
	var row := _lead({"key":"a"})
	session.mirror.apply({"type":"world.snapshot", "rev":1, "agents":{"a":row},
		"machines":{"sky":{"id":"sky", "state":"connected", "freshness":"live", "drive":true}}})
	var desk := Desk.new()
	session.add_child(desk)
	desk.setup(session)
	desk.mic.stream = null
	session.focus("a")
	var panel := desk.seated_panel
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = Vector2(1920, 1080)
	desk.open_seated(true)
	panel.advance(0.2)

	check(panel.dismiss_enabled, "dismiss icon enabled for live driveable lead")
	var drect := panel.dismiss_rect()
	check(drect.has_area() and panel.target_rect().encloses(drect), "dismiss icon rect sits inside top-right bezel")
	check(drect.position.x > panel.target_rect().get_center().x and drect.position.y < panel.target_rect().get_center().y,
		"dismiss icon is in top-right corner")

	# Hover tracks on motion without consuming motion.
	var motion := InputEventMouseMotion.new()
	motion.position = drect.get_center()
	check(not desk.handle(motion), "mouse motion over dismiss icon is never consumed")
	check(panel._dismiss_hovered, "motion inside icon sets hover state")
	motion.position = panel.target_rect().get_center()
	check(not desk.handle(motion), "mouse motion away is never consumed")
	check(not panel._dismiss_hovered, "motion outside icon clears hover state")

	# Left click inside icon emits dismiss_requested without triggering stand_requested.
	var dismiss_clicks: Array[int] = [0]
	var stand_clicks: Array[int] = [0]
	desk.dismiss_requested.connect(func() -> void: dismiss_clicks[0] += 1)
	desk.stand_requested.connect(func() -> void: stand_clicks[0] += 1)
	var click := InputEventMouseButton.new()
	click.pressed = true
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = drect.get_center()
	check(desk.handle(click) and dismiss_clicks[0] == 1 and stand_clicks[0] == 0,
		"left click on icon emits dismiss_requested without standing")

	# Margin click still stands up.
	click.position = Vector2(4, 4)
	check(desk.handle(click) and stand_clicks[0] == 1 and dismiss_clicks[0] == 1,
		"margin click still triggers stand_requested")

	# Hidden when read-only or helper.
	session.mirror.machines.sky.drive = false
	session.mirror.changed.emit()
	check(not panel.dismiss_enabled and not panel.dismiss_rect().has_area(), "icon hidden when machine is read-only")
	session.mirror.machines.sky.drive = true
	row.helper = true
	session.mirror.changed.emit()
	check(not panel.dismiss_enabled and not panel.dismiss_rect().has_area(), "icon hidden for helpers")
	session.free()


func test_gaze_prompt_secondary_hint() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var prefs := (tree.root.get_node("Session") as SessionState).comfort
	var view := SubViewport.new()
	view.size = Vector2i(1536, 864)
	tree.root.add_child(view)
	var feedback := Feedback.new()
	view.add_child(feedback)
	feedback.setup(prefs)
	var action := feedback.find_child("Action", true, false) as Label
	var secondary := feedback.find_child("Secondary", true, false) as Label
	check(secondary != null and secondary.mouse_filter == Control.MOUSE_FILTER_IGNORE, "secondary label exists and ignores mouse")

	feedback.aim(true, "Atlas", "X  Dismiss")
	check(action.visible and action.text.ends_with(" · Atlas"), "primary prompt text unchanged")
	check(secondary.visible and secondary.text == "X  Dismiss", "secondary hint displays cleanly")
	check(view.get_visible_rect().encloses(secondary.get_global_rect()), "secondary hint fits viewport")
	check(not secondary.get_global_rect().intersects(action.get_global_rect()), "secondary hint does not overlap main plate")

	feedback.aim(true, "Settings")
	check(action.visible and not secondary.visible, "secondary hint hides when omitted")

	feedback.aim(true, "Atlas", "X  Dismiss")
	check(secondary.visible, "secondary hint reappears for dismissible lead")
	feedback.aim(false, "")
	check(not secondary.visible, "secondary hint hides when not roaming")
	view.free()


func test_dismiss_card_enter_confirm_and_in_flight_link_loss() -> void:
	var ctx := _setup_card({"conv:sky:a":_lead()})
	var session: SessionState = ctx.session
	var peer: Peer = ctx.peer
	var card: DismissCard = ctx.card

	card.open("conv:sky:a")
	var enter := InputEventKey.new()
	enter.pressed = true
	enter.keycode = KEY_ENTER
	card._input(enter)
	check(peer.frames.size() == 1 and str(peer.frames[0].type) == "agent.dismiss", "Enter confirms dismiss")

	# Pressing Escape while in flight must NOT close the card.
	var esc := InputEventKey.new()
	esc.pressed = true
	esc.keycode = KEY_ESCAPE
	card._input(esc)
	check(card.visible, "Escape does not close while dismiss is in flight")

	# Link drop while waiting for receipt transitions to unknown error and re-enables Cancel.
	peer.state = Peer.State.RECONNECTING
	check(card.visible, "link drop while sending keeps card open with unknown error")
	check(_visible_labels(card).has("Could not confirm close — check Ovis"), "link drop shows unknown status")
	var cancel_btn := _find_button(card, "Cancel")
	var dismiss_btn := _find_button(card, "Dismiss")
	check(not cancel_btn.disabled and dismiss_btn.disabled, "Cancel enabled and Dismiss disabled after link drop")
	card._input(enter)
	check(not card.visible and peer.frames.size() == 1, "Enter closes error state without retrying")
	session.free()
