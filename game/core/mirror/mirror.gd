extends RefCounted

signal changed

var rev := -1
var agents: Dictionary = {}
var machines: Dictionary = {}
var needs_snapshot := true


func apply(frame: Dictionary) -> bool:
	var next: int = frame.rev
	if frame.type == "world.snapshot":
		var new_agents: Dictionary = frame.agents
		var new_machines: Dictionary = frame.machines
		agents = new_agents.duplicate()
		machines = new_machines.duplicate()
	elif not needs_snapshot and frame.get("baseRev") == rev and next == rev + 1:
		for op: Dictionary in frame.ops:
			var records := agents if op.collection == "agents" else machines
			if op.op == "put":
				records[op.key] = op.value
			else:
				records.erase(op.key)
	else:
		needs_snapshot = true
		changed.emit()
		return false
	rev = next
	needs_snapshot = frame.get("needsSnapshot", false)
	changed.emit()
	return true
