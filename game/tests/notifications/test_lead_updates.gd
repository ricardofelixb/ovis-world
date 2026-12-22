extends "lead_fixture.gd"


func test_only_new_unseen_final_lead_finishes() -> void:
	_start()
	var working := {"attention":"working", "finish":null, "finishSeen":false}
	var done := {"attention":"done", "finish":{"epoch":"first", "id":1}}
	_patch([_put("a", working), _put("new", done), _put("c", done), _put("d", done)])
	_patch([_put("a", done), _put("b", done), _put("b", working)])
	_patch([_put("a", {"finish":{"epoch":"first", "id":2}, "finishSeen":true})])
	_patch([_put("a", working)])
	_patch([_put("a", {"attention":"done", "finish":{"epoch":"first", "id":2}})])
	check(alerts.is_empty(), "snapshot, helpers, new rows, intermediate and seen finishes are baselines")
	_patch([_put("a", {"finish":{"epoch":"first", "id":3}})])
	_patch([_put("a", {"changedAt":33})])
	_patch([_put("a", working)])
	_patch([_put("a", done)])
	_patch([_put("a", {"finish":{"epoch":"second", "id":1}})])
	_patch([_put("b", {"attention":"done"}), _put("b", {"attention":"done"})])
	check(alerts == ["Finished", "Finished", "Finished"], "new receipts by epoch or one receiptless done edge")
	session.free()


func test_explicit_requests_and_escalation_not_repaints() -> void:
	_start()
	var need := {"needsYou":true}
	_patch([_put("c", need), _put("d", need), _put("a", need)])
	_patch([_put("a", {"helpers":["c"]})])
	_patch([_put("a", {"pendingPrompt":true, "finish":{"id":2}})])
	_patch([_put("a", {"pendingPrompt":true})])
	_patch([_put("a", {"pendingPrompt":false})])
	_patch([_put("a", {"needsYou":false})])
	_patch([_put("b", {"needsYou":true, "pendingPrompt":true})])
	check(alerts == ["Needs you", "Approval", "Approval"], "only rising edges, prompt wins")
	session.free()


func test_recovery_is_silent() -> void:
	_start()
	_patch([_put("b", {"freshness":"stale"})])
	_patch([_put("b", {"freshness":"live", "needsYou":true})])
	session.link.receive({"v":1, "type":"link.state", "state":"reconnecting"})
	_patch([_put("a", {"needsYou":true})])
	_snapshot()
	session.link.receive({"v":1, "type":"link.state", "state":"connected"})
	session.link.receive({"v":1, "type":"world.patch", "rev":7, "ops":[_put("a", {"needsYou":true})]})
	_snapshot()
	check(alerts.is_empty(), "no stale, gap, or reconnect alerts")
	_patch([_put("b", {"needsYou":true})])
	check(alerts == ["Needs you"], "first live edge after snapshot")
	session.free()


func test_hidden_machine_updates_are_muted_without_late_replay_on_unhide() -> void:
	const Comfort = preload("res://core/settings/comfort.gd")
	var path := "user://updates-hidden-%d.cfg" % Time.get_ticks_usec()
	session.comfort = Comfort.new(path)
	var seen_previous: Array[Dictionary] = []
	updates.updated.connect(func(prev: Dictionary, _batch: Dictionary) -> void:
		if not prev.is_empty():
			seen_previous.append(prev.duplicate()))
	_start()
	_patch([_put("a", {"machineId":"m1", "attention":"working"}), _put("b", {"machineId":"m2", "attention":"working"})])
	alerts.clear()
	seen_previous.clear()
	session.comfort.set_machine_hidden("m2", true)
	_patch([_put("b", {"needsYou":true})])
	_patch([_put("b", {"needsYou":false, "attention":"done", "finish":{"epoch":"hidden", "id":1}})])
	check(alerts.is_empty() and seen_previous.is_empty(), "hidden machine produces no alerts or board updates")
	_patch([_put("a", {"needsYou":true})])
	check(alerts == ["Needs you"], "visible machine still alerts")
	alerts.clear()
	session.comfort.set_machine_hidden("m2", false)
	check(alerts.is_empty(), "unhiding does not replay muted alerts")
	_patch([_put("b", {"attention":"working"})])
	_patch([_put("b", {"attention":"done", "finish":{"epoch":"hidden", "id":1}})])
	check(alerts.is_empty(), "finish receipt seen while hidden stays suppressed")
	_patch([_put("b", {"attention":"done", "finish":{"epoch":"hidden", "id":2}})])
	check(alerts == ["Finished"], "new finish after unhide alerts normally")
	session.free()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
