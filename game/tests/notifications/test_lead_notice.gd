extends "lead_fixture.gd"

var hud := preload("res://core/interaction/lead_notice.gd").new()
var screen := SubViewport.new()
var composer := LineEdit.new()


func _mount() -> void:
	_start()
	session.add_child(screen)
	screen.size = Vector2i(280, 360)
	screen.add_child(composer)
	composer.grab_focus()
	session.comfort.values.master = 0
	session.comfort.values.captions = false
	session.reduced_motion = true
	screen.add_child(hud)
	hud.setup(session, updates)


func test_notice_is_readable_and_passive_until_expiry() -> void:
	_mount()
	_patch([_put("b", {"attention":"done", "paneName":"Atlas", "label":"Other", "machineId":"id1", "workspaceLabel":"Launch"}),
		{"op":"put", "collection":"machines", "key":"id1", "value":{"name":"Studio"}}])
	var card := hud.get_node("Card") as Control
	check(hud.visible and hud.layer == 2 and card.modulate.a == 1, "visible above terminal even when muted, no motion")
	check((card.get_node("Conductor") as Label).text == "Atlas", "pane name first")
	check((card.get_node("Context") as Label).text == "Launch  ·  Studio", "safe workspace and machine")
	check(screen.get_visible_rect().encloses(card.get_rect()) and card.get_rect().end.y < 180, "fits above composer")
	for node: Control in hud.find_children("*", "Control", true, false):
		check(node.mouse_filter == Control.MOUSE_FILTER_IGNORE and node.focus_mode == Control.FOCUS_NONE, "passive " + node.name)
	check(screen.gui_get_focus_owner() == composer, "composer keeps keyboard focus")
	hud.advance(6)
	check(not hud.visible and not hud.is_processing(), "expires without a timer left running")
	session.free()


func test_bursts_prioritize_requests_without_leaking_ids_or_stale_cards() -> void:
	_mount()
	var seeds := []
	for i in 8:
		seeds.append(_put(str(i), {"attention":"working"}))
	_patch(seeds)
	for i in 8:
		_patch([_put(str(i), {"attention":"done"})])
	_patch([_put("b", {"needsYou":true, "pendingPrompt":true, "paneName":"id1", "machineId":"id1",
		"workspaceLabel":"/private/path", "label":"hidden\ntext", "agentKind":"Pi"})])
	var status := hud.get_node("Card/Status") as Label
	check(status.text == "Approval" and (hud.get_node("Card/Conductor") as Label).text == "Pi", "urgent preemption and safe fallback")
	check((hud.get_node("Card/Context") as Label).text == "Workspace  ·  Machine", "never show paths or ids")
	_patch([_put("b", {"helper":true})])
	check(status.text == "Finished", "drop demoted lead")
	for i in 3:
		hud.advance(6)
	check(not hud.visible, "bounded to four including current")
	_patch([_put("a", {"needsYou":true})])
	check(hud.visible and status.text == "Needs you", "live request")
	session.link.receive({"v":1, "type":"link.state", "state":"reconnecting"})
	check(not hud.visible, "clear immediately on host disconnect")
	session.free()
