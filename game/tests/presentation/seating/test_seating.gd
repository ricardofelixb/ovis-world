extends "res://tests/case.gd"

const Seating = preload("res://core/presentation/seating.gd")


func _roster(count: int) -> Dictionary:
	var agents := {}
	for i in count:
		var machine := "pc%d" % (i % 2)
		var key := "conv:%s:%03d" % [machine, i]
		agents[key] = {"machineId": machine, "workspaceId": str(i % 3), "label": "Same"}
	return agents


func test_twelve_desks_per_floor_across_all_machines_and_workspaces() -> void:
	var seats := Seating.new()
	for count: int in [0, 1, 12, 13, 24, 25]:
		var agents := _roster(count)
		seats.reconcile(agents)
		check(seats.floor_count == maxi(1, ceili(count / 12.0)), "floors for %d leads" % count)
		var remaining := agents.keys()
		for floor_number in range(1, seats.floor_count + 1):
			for desk in range(1, 13):
				var key := seats.occupant(floor_number, desk)
				if remaining.is_empty():
					check(key.is_empty(), "unused desk")
				else:
					check(remaining.has(key), "one desk per lead")
					check(seats.location(key) == Vector2i(floor_number, desk), "address round trip")
					remaining.erase(key)
		check(remaining.is_empty(), "every lead seated")
	check(seats.location("missing") == Vector2i.ZERO, "no address for unknown agent")
	check(seats.occupant(1, 13) == "" and seats.occupant(2, 0) == "", "desks never wrap")
	check(seats.occupant(0, 1) == "" and seats.occupant(4, 1) == "", "no such floor")


func test_helpers_share_the_top_reachable_desk_even_with_broken_parent_links() -> void:
	var agents := {
		"top": {"machineId": "pc", "workspaceId": "a", "parentKey": null},
		"middle": {"machineId": "pc", "workspaceId": "b", "parentKey": "top"},
		"bottom": {"machineId": "pc", "parentKey": "middle"},
		"remote": {"machineId": "other", "parentKey": "top"},
		"orphan": {"machineId": "pc", "helper": true, "parentKey": "missing"},
		"self": {"machineId": "pc", "parentKey": "self"},
		"cycle-b": {"machineId": "pc", "parentKey": "cycle-a"},
		"cycle-a": {"machineId": "pc", "parentKey": "cycle-b"},
		"branch": {"machineId": "pc", "parentKey": "cycle-b"},
	}
	var before := agents.duplicate(true)
	var seats := Seating.new()
	seats.reconcile(agents)
	check(agents == before, "display grouping does not change the mirror")
	for lead: String in ["top", "remote", "orphan", "self", "cycle-a"]:
		var address := seats.location(lead)
		check(seats.lead_for(lead) == lead and seats.occupant(address.x, address.y) == lead, lead)
	check(seats.helpers("top") == ["bottom", "middle"], "flatten helpers across workspaces")
	check(seats.helpers("cycle-a") == ["branch", "cycle-b"], "one deterministic lead per cycle")
	check(seats.lead_for("bottom") == "top" and seats.location("bottom") == seats.location("top"), "shared address")
	check(seats.helpers("middle").is_empty() and seats.occupant(1, 6) == "", "helpers take no desks")
	check(seats.lead_for("missing") == "" and seats.helpers("missing").is_empty(), "unknown key")
	agents.erase("top")
	seats.reconcile(agents)
	check(seats.helpers("top").is_empty() and seats.helpers("middle") == ["bottom"], "promote orphan")


func test_churn_fills_holes_without_moving_survivors_and_bounds_sparse_floors() -> void:
	var seats := Seating.new()
	var agents := _roster(25)
	seats.reconcile(agents)
	var survivor := seats.occupant(3, 1)
	var removed := seats.occupant(1, 4)
	agents.erase(removed)
	agents[survivor] = {"machineId": "pc1", "paneId": "new", "workspaceId": "new",
		"label": "Renamed", "attention": "done", "finishSeen": true}
	seats.reconcile(agents)
	check(seats.occupant(1, 4) == "" and seats.location(removed) == Vector2i.ZERO, "release desk")
	check(seats.occupant(3, 1) == survivor, "completion and pane moves do not compact seats")
	agents["aaa"] = {"machineId": "slow"}
	seats.reconcile(agents)
	check(seats.occupant(1, 4) == "aaa", "late machine fills the first vacancy")
	check(seats.occupant(3, 1) == survivor, "insertion does not reshuffle")
	agents = _roster(240)
	seats.reconcile(agents)
	var last := seats.occupant(20, 12)
	seats.reconcile({last: agents[last]})
	check(seats.floor_count == 1 and seats.occupant(1, 1) == last, "do not keep 19 empty floors")
	seats.reconcile({})
	check(seats.floor_count == 1 and seats.occupant(1, 1) == "", "empty office")
