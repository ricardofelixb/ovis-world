extends "res://tests/case.gd"

const Loader = preload("res://core/world_loader.gd")
const SessionState = preload("res://core/session.gd")
const Idle = preload("res://worlds/meridian/desk/idle_screen.gd")


func test_reconnecting_does_not_replay_a_celebration() -> void:
	var cues := preload("res://core/presentation/desk_cues.gd").new()
	var done := {"key":"a", "attention":"done", "finish":{"pc":"m", "pane":"p", "epoch":"e", "id":2}}
	cues.apply(done, false, false)
	check(cues.pose == &"done-unseen", "celebrate a new finish")
	cues.apply(done, true, false)
	cues.apply(done.duplicate(true), false, false)
	check(cues.pose == &"idle", "a reconnect is not a new finish")
	cues.apply({"key":"a", "attention":"working"}, false, false)
	done.finish.id = 3
	cues.apply(done, false, false)
	check(cues.pose == &"done-unseen", "a later finish celebrates again")


func test_stale_patch_and_revision_gap_dim_without_a_followup_frame() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var session := root.get_node("Session") as SessionState
	var loader := Loader.new()
	root.add_child(loader)
	loader.switch_to(&"testbench")
	var desk := loader.binder
	var working := {"key":"a", "attention":"working"}
	for base: int in [1, 9]:
		session.link.receive({"type":"world.snapshot", "v":1, "rev":1, "agents":{"a":working}, "machines":{}})
		check(desk.stations[0].cues.steam, "fresh state")
		session.link.receive({"type":"world.patch", "v":1, "rev":2, "baseRev":base, "ops":[], "needsSnapshot":base == 1})
		check(not desk.stations[0].cues.steam and desk.board.header == "RECONNECTING", "dim immediately on stale or rejected patch")
	session.mirror.apply({"type":"world.snapshot", "rev":3, "machines":{}, "agents":{}})
	loader.free()


func test_status_edges_do_not_invent_output() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var session := root.get_node("Session") as SessionState
	var loader := Loader.new()
	root.add_child(loader)
	loader.switch_to(&"testbench")
	var binder := loader.binder
	var counts: Array[int] = []
	binder.needs_you_changed.connect(func(n: int) -> void: counts.append(n))
	var cues := binder.stations[0].cues
	check(not cues.steam and not cues.raised and cues.intensity == 0, "quiet on startup")
	var a := {"key":"a", "machineId":"pc", "label":"Ada", "attention":"blocked", "needsYou":true}
	for state: String in ["blocked", "blocked", "working", "done", "done", "idle"]:
		a.attention = state
		a.needsYou = state == "blocked"
		session.mirror.apply({"type":"world.snapshot", "rev":1, "machines":{}, "agents":{"a":a.duplicate()}})
		check(cues.raised == (state == "blocked") and cues.steam == (state == "working"), "immediate cues: " + state)
		check(cues.pose == ("done-unseen" if state == "done" else state), "map status to mascot")
		check(cues.intensity == 0, "status isn't terminal activity")
	check(counts == [1, 0], "notify only on edges")
	session.mirror.apply({"type":"world.snapshot", "rev":2, "machines":{}, "agents":{}})
	loader.free()


func test_finished_desk_keeps_steady_mint_glow_and_raised_flag_until_seen() -> void:
	var desk := preload("res://worlds/meridian/desk/hero_desk.tscn").instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	var cues := preload("res://core/presentation/desk_cues.gd").new()
	cues.mount(desk)
	var screen := desk.get_node("Terminal/Idle") as Idle
	var flag := desk.get_node("flag") as Node3D
	var bulb := desk.get_node("lamp/Bulb") as SpotLight3D
	var done := {"key":"a", "attention":"done", "freshness":"live", "finish":{"pc":"m", "pane":"p", "epoch":"e", "id":1}}
	cues.apply(done, false, true)
	screen.show_agent(done, 0, false)
	check(cues.finished and not cues.raised, "unseen finish marks finished cue, not blocked")
	check(is_zero_approx(flag.rotation_degrees.z), "unseen finish raises the desk flag")
	check(bulb.light_color == Color("89e6c4") and bulb.light_energy > 3.0, "steady mint lamp glow on finished desk")
	check(screen.alert == "FINISHED", "idle monitor shows finished banner while unseen")
	var sheep := cues.actor as Node3D
	check(sheep != null, "sheep spawned on desk")
	if sheep:
		for i in 60:
			sheep.call("advance", 0.1)
	check(is_zero_approx(flag.rotation.z), "flag stays upright after one-shot celebration ends")
	var seen := done.merged({"finishSeen":true}, true)
	cues.apply(seen, false, true)
	screen.show_agent(seen, 0, false)
	check(not cues.finished and not cues.raised, "seen finish clears finished cue")
	check(is_equal_approx(flag.rotation_degrees.z, -96.0), "seen finish lowers the desk flag")
	check(bulb.light_color == Color("ffdeb9") and is_equal_approx(bulb.light_energy, 1.4), "lamp returns to warm idle")
	check(screen.alert == "", "idle monitor clears finished banner once seen")
	if sheep:
		for i in 10:
			sheep.call("advance", 0.1)
	check(is_equal_approx(flag.rotation_degrees.z, -96.0), "flag stays lowered once seen")
	var helper_done := done.merged({"helper":true}, true)
	cues.apply(helper_done, false, true)
	check(not cues.finished and is_equal_approx(flag.rotation_degrees.z, -96.0), "helpers do not raise finished desk cue")
	desk.free()
