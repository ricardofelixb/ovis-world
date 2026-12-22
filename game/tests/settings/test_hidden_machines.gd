extends "res://tests/case.gd"

const Comfort = preload("res://core/settings/comfort.gd")
const Presets = preload("res://core/settings/presets.gd")
const GraphicsCard = preload("res://core/settings/graphics_card.gd")
const SessionState = preload("res://core/session.gd")


func test_hidden_machines_persist_as_digests_and_reject_invalid_entries() -> void:
	var path := "user://hidden-machines-%d.cfg" % Time.get_ticks_usec()
	var prefs := Comfort.new(path)
	check(not prefs.is_machine_hidden("studio-pc"), "machines start visible")
	prefs.set_machine_hidden("studio-pc", true)
	check(prefs.is_machine_hidden("studio-pc"), "hidden machine reports hidden")
	check(prefs.is_agent_hidden({"machineId": "studio-pc"}), "agent on hidden machine reports hidden")
	check(not prefs.is_agent_hidden({"machineId": "other-pc"}), "agent on other machine stays visible")
	prefs.set_machine_hidden("", true)
	check(prefs.hidden_machines.size() == 1, "blank machine id is ignored")
	var raw := FileAccess.get_file_as_string(path)
	check(not raw.contains("studio-pc"), "raw machine id never leaves memory")
	check(raw.contains("studio-pc".sha256_text()), "only sha256 digest is written")
	check(Presets.new(path).save() == OK, "graphics save coexists with hidden machines")
	var cfg := ConfigFile.new()
	check(cfg.load(path) == OK, "reload raw cfg")
	cfg.set_value("machines", "hidden", [
		"studio-pc".sha256_text().to_upper(),
		"studio-pc".sha256_text(),
		"raw-id",
		"z".repeat(64),
		42,
	])
	check(cfg.save(path) == OK, "save mixed hidden entries")
	var reloaded := Comfort.new(path)
	check(reloaded.hidden_machines == ["studio-pc".sha256_text()], "valid digests normalize and deduplicate; invalid entries ignored")
	check(reloaded.is_machine_hidden("studio-pc"), "hidden machine survives restart")
	reloaded.set_machine_hidden("studio-pc", false)
	check(not reloaded.is_machine_hidden("studio-pc"), "unhiding clears hidden state")
	check(not Comfort.new(path).is_machine_hidden("studio-pc"), "unhiding survives restart")
	DirAccess.remove_absolute(path)


func test_settings_card_lists_toggles_and_updates_voice_support() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var session := root.get_node("Session") as SessionState
	var saved_comfort := session.comfort
	var saved_state := session.link.state
	var saved_host := session.link.host_state
	var saved_machines := session.mirror.machines.duplicate(true)
	var saved_agents := session.mirror.agents.duplicate(true)
	var saved_needs := session.mirror.needs_snapshot
	var path := "user://card-machines-%d.cfg" % Time.get_ticks_usec()
	session.comfort = Comfort.new(path)
	session.link.state = SessionState.Link.State.READY
	session.link.host_state = "connected"
	session.mirror.apply({"type": "world.snapshot", "rev": session.mirror.rev + 1, "machines": {}, "agents": {}})
	var view := SubViewport.new()
	view.size = Vector2i(1280, 720)
	root.add_child(view)
	var card := GraphicsCard.new()
	view.add_child(card)
	check(not card._machine_controls.visible, "machines section hidden when no machines are connected")

	session.mirror.apply({
		"type": "world.snapshot",
		"rev": session.mirror.rev + 1,
		"machines": {
			"m1": {"id": "m1", "name": "Studio", "state": "connected", "freshness": "live", "speech": true},
			"m2": {"id": "m2", "name": "/private/host", "state": "connected", "freshness": "live", "speech": false},
		},
		"agents": {
			"a1": {"key": "a1", "machineId": "m1", "freshness": "live", "capabilities": {"speak": true, "dictate": true}},
		},
	})
	check(card._machine_controls.visible, "machines section appears when machines are connected")
	check(card._voice_controls.visible, "voices section visible while speech machine is shown")
	check(card._machine_toggles.size() == 2, "one toggle per connected machine")
	check(card._machine_toggles["m1"].text == "Studio" and card._machine_toggles["m1"].button_pressed, "visible machine checked with safe name")
	check(card._machine_toggles["m2"].text == "Machine" and card._machine_toggles["m2"].button_pressed, "path-like machine name sanitized")
	check(card._machines_fold.text == "▸  Machines", "collapsed label shows no hidden count initially")

	card._machines_fold.button_pressed = true
	card._machine_toggles["m1"].button_pressed = false
	check(session.comfort.is_machine_hidden("m1"), "unchecking machine hides it")
	check(card._machines_fold.text == "▾  Machines · 1 hidden", "disclosure shows hidden count")
	check(not session.speech_supported() and not card._voice_controls.visible, "hiding the only speech machine disables speech controls")

	card._machine_toggles["m1"].button_pressed = true
	check(not session.comfort.is_machine_hidden("m1"), "rechecking machine unhides it")
	check(card._machines_fold.text == "▾  Machines", "hidden count clears when all machines are visible")
	check(session.speech_supported() and card._voice_controls.visible, "unhiding restores speech controls")

	card.hide()
	check(not card._machines_fold.button_pressed, "closing settings collapses machines section")

	view.free()
	session.comfort = saved_comfort
	session.link.state = saved_state
	session.link.host_state = saved_host
	session.mirror.apply({"type": "world.snapshot", "rev": session.mirror.rev + 1, "machines": saved_machines, "agents": saved_agents})
	session.mirror.needs_snapshot = saved_needs
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
