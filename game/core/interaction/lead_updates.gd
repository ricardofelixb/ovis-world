extends Node

# One decision per accepted patch for both the desk sounds and the HUD.
signal updated(previous_leads: Dictionary, alerts: Dictionary)
signal cleared

const SessionState = preload("res://core/session.gd")
const Board = preload("res://core/presentation/operations_board.gd")
const FINISHED := "Finished"
const NEEDS := "Needs you"
const APPROVAL := "Approval"
var _session: SessionState
var _link: SessionState.Link
var _previous := {}
var _receipts := {}


func setup(session: SessionState) -> void:
	_session = session
	_link = session.link
	_link.received.connect(_received)
	_link.state_changed.connect(_invalidate)
	_link.mirror.changed.connect(_check_gap)
	if live():
		_baseline()


func _exit_tree() -> void:
	if _link:
		if _link.received.is_connected(_received):
			_link.received.disconnect(_received)
		if _link.state_changed.is_connected(_invalidate):
			_link.state_changed.disconnect(_invalidate)
		if _link.mirror.changed.is_connected(_check_gap):
			_link.mirror.changed.disconnect(_check_gap)


func live() -> bool:
	return _link.state == SessionState.Link.State.READY and _link.host_state == "connected" and not _link.mirror.needs_snapshot


static func lead(agent: Dictionary) -> bool:
	return not agent.is_empty() and not Board._helper(agent) and agent.get("freshness", "live") == "live"


func _invalidate() -> void:
	_previous.clear()
	cleared.emit()


func _check_gap() -> void:
	# Rejected revisions do not emit received.
	if _link.mirror.needs_snapshot:
		_invalidate()


func _baseline() -> void:
	cleared.emit()
	_previous = _link.mirror.agents.duplicate()
	for key: String in _previous:
		var agent: Dictionary = _previous[key]
		_remember(key, agent)


func _received(frame: Dictionary) -> void:
	if not is_inside_tree():
		return
	match frame.type:
		"world.snapshot":
			# Discovery publishes the new snapshot just before 'connected'.
			_baseline()
		"link.state":
			if not live():
				_invalidate()
		"world.patch":
			if not live():
				_baseline()
				return
			var keys := {}
			for op: Dictionary in frame.ops:
				if op.collection == "agents":
					keys[op.key] = true
			var previous_leads := {}
			var alerts := {}
			for key: String in keys:
				var before: Dictionary = _previous.get(key, {})
				var agent: Dictionary = _link.mirror.agents.get(key, {})
				if agent.is_empty():
					_previous.erase(key)
					continue
				_previous[key] = agent
				var fresh := _remember(key, agent)
				if _session and (_session.is_agent_hidden(agent) or _session.is_agent_hidden(before)):
					continue
				if lead(before) and lead(agent):
					previous_leads[key] = before
					var kind := _edge(before, agent, fresh)
					if kind:
						alerts[key] = kind
			updated.emit(previous_leads, alerts)


# Keep the high-water mark even across working/seen rows and reconnects.
func _remember(key: String, agent: Dictionary) -> bool:
	if not agent.get("finish") is Dictionary:
		return false
	var finish: Dictionary = agent.finish
	var last: Dictionary = _receipts.get(key, {})
	if finish == last:
		return false
	var same_epoch: bool = finish.get("epoch") == last.get("epoch") and finish.get("pane") == last.get("pane")
	if same_epoch and finish.has("id") and last.has("id") and finish.id <= last.id:
		return false
	_receipts[key] = finish
	return true


static func _edge(before: Dictionary, agent: Dictionary, fresh: bool) -> String:
	if agent.get("pendingPrompt", false):
		return "" if before.get("pendingPrompt", false) else APPROVAL
	if agent.get("needsYou", false):
		return "" if before.get("needsYou", false) else NEEDS
	if agent.get("attention") == "done" and not agent.get("finishSeen", false):
		if fresh or (not agent.get("finish") and before.get("attention") != "done"):
			return FINISHED
	return ""
