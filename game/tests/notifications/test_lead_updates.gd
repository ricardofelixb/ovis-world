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
