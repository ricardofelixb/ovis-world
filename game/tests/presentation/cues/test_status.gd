extends "res://tests/case.gd"

const Loader = preload("res://core/world_loader.gd")
const SessionState = preload("res://core/session.gd")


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
