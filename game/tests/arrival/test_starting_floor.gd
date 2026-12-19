extends "res://tests/case.gd"

const StartingFloor = preload("res://core/arrival/starting_floor.gd")
const Seating = preload("res://core/presentation/seating.gd")

var path := "user://starting-floor-%d.json" % Time.get_ticks_usec()
var seats := Seating.new()
var machines := {"east-id":{"state":"connected", "name":"Sky"}, "west-id":{"state":"connected", "name":"Orchard"}}


func test_restart_follows_machine_and_ordinal_not_address_or_name() -> void:
	var agents := {}
	seats.reconcile(agents, "", Vector2i.ZERO, machines)
	for i in 4:
		agents[str(i)] = {"machineId":"east-id", "workspaceId":"private-%d" % i}
	seats.reconcile(agents, "", Vector2i.ZERO, machines)
	var pref := StartingFloor.new(seats, path)
	check(seats.floor_machine(2) == "east-id" and seats.floor_machine(3) == "west-id" and pref.toggle(2), "star adjacent overflow")
	var saved := FileAccess.get_file_as_string(path)
	var contents: Dictionary = JSON.parse_string(saved)
	check(contents == {"machine":"east-id".sha256_text(), "ordinal":2.0}, "only digest and owner ordinal leave memory")
	var restart := Seating.new()
	pref = StartingFloor.new(restart, path)
	machines["south-id"] = {"state":"connected"}
	restart.reconcile({}, "", Vector2i.ZERO, {"west-id":machines["west-id"], "south-id":machines["south-id"]})
	check(pref.resolve(true) == 0, "do not follow a different machine")
	machines["east-id"].name = "Observatory"
	restart.reconcile({}, "", Vector2i.ZERO, machines)
	check(pref.resolve() == 0 and pref.resolve(true) == 3, "fallback is the renamed machine's first floor, not a new star")
	check(FileAccess.get_file_as_string(path) == saved, "fallback never overwrites overflow")
	restart.reconcile(agents, "", Vector2i.ZERO, machines)
	check(pref.resolve() == 4, "restore the second floor when it returns")
	check(pref.toggle(1) and StartingFloor.new(restart, path).resolve() == 1, "replace with idle machine")
	check(pref.toggle(1) and StartingFloor.new(restart, path).resolve() == 0, "clear survives restart")


func test_reject_invalid_files_and_unowned_floors() -> void:
	check(not StartingFloor.new(seats, path).toggle(1) and not FileAccess.file_exists(path), "no owner for the placeholder floor")
	seats.reconcile({}, "", Vector2i.ZERO, machines)
	var id := "east-id".sha256_text()
	for data: String in ["[", "null", "{}", "x".repeat(1024), JSON.stringify({"machine":"east-id", "ordinal":1}),
		JSON.stringify({"machine":id, "ordinal":1, "raw":"private"}), JSON.stringify({"machine":false, "ordinal":1})]:
		_invalid(data)
	for value: Variant in [null, true, "1", -1, 0, 1.5, 1000001]:
		_invalid(JSON.stringify({"machine":id, "ordinal":value}))
	DirAccess.remove_absolute(path)


func _invalid(data: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(data)
	file.close()
	check(StartingFloor.new(seats, path).resolve(true) == 0, "ignore invalid preference")
