extends "res://tests/case.gd"

const Link = preload("res://core/link/link.gd")
var base := ProjectSettings.globalize_path("res://../contracts/ipc/v1/")
var frames: Array[Dictionary]


func _init() -> void:
	var golden: Array = JSON.parse_string(FileAccess.get_file_as_string(base + "golden.json"))
	frames.assign(golden)


func test_contract() -> void:
	var schema: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(base + "message.schema.json"))
	var variants: Array = schema.oneOf
	check(variants.size() == frames.size(), "all variants represented")
	for i in frames.size():
		var frame: Dictionary = frames[i]
		var variant: Dictionary = variants[i]
		var required: Array = variant.required
		check(str(frame.v) == str(schema.properties.v.const) and str(frame.type) == str(variant.properties.type.const), "type and version")
		check(frame.has_all(required), "required fields for %s" % frame.type)


func test_rebuild_after_gap() -> void:
	var link := Link.new()
	link.receive(frames[1])
	check(link.state == Link.State.READY, "welcome")
	link.receive(frames[3])
	var gap: Dictionary = frames[4].duplicate(true)
	gap.baseRev = 3
	check(link.receive(gap) == {"v": 1, "type": "world.resync"}, "request snapshot on gap")
	check(link.mirror.rev == 4 and link.mirror.machines.has("local"), "gap leaves model intact")
	link.receive(frames[3])
	link.receive(frames[4])
	check(link.mirror.rev == 5 and link.mirror.machines.keys() == ["sky"], "apply remove and put")
	link.receive(frames[3])
	check(link.mirror.rev == 4 and not link.mirror.machines.has("sky"), "restart replaces mirror")
	link.receive(frames[2])
	check(link.state == Link.State.INCOMPATIBLE and link.status() == "Update Ovis World", "version refusal")
