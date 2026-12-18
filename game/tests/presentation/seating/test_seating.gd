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
