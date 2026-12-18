extends "res://tests/case.gd"

const Loader = preload("res://core/world_loader.gd")
const SessionState = preload("res://core/session.gd")


func test_cut_places_user_and_refusal_keeps_current_world() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := tree.root.get_node("Session") as SessionState
	var loader := Loader.new()
	tree.root.add_child(loader)
	var ready_worlds: Array[Node3D] = []
	var missing := PackedStringArray()
	loader.world_ready.connect(func(world: Node3D) -> void: ready_worlds.append(world))
	loader.world_refused.connect(func(_id: StringName, errors: PackedStringArray) -> void: missing.append_array(errors))
	session.reduced_motion = true
	session.mirror.apply({"type":"world.snapshot", "rev":1, "machines":{}, "agents":{"term:local:one":{"key":"term:local:one"}}})
	session.focus("term:local:one")
	loader.switch_to(&"testbench")
	check(ready_worlds.size() == 1, "cut is synchronous")
	var first := ready_worlds[0]
	var arrival := first.get_node("arrival") as Node3D
	check(loader.user.global_transform == arrival.global_transform, "placed at arrival")
	var incomplete := PackedScene.new()
	var broken := Node3D.new()
	incomplete.pack(broken)
	broken.free()
	incomplete.take_over_path("res://worlds/broken/broken.tscn")
	loader.switch_to(&"broken")
	check(missing.has("arrival") and missing.has("rack"), "refusal lists missing anchors")
	check(ready_worlds.size() == 1 and first.is_inside_tree(), "keep the previous scene")
	loader.switch_to(&"testbench")
	check(ready_worlds.size() == 2 and not first.is_inside_tree(), "replace the world")
	var desk := ready_worlds[1].get_node("desk_slot_reading_room")
	check(str(desk.get_meta(&"agent_key")) == "term:local:one", "bind the new desk by agent key")
	session.focus("")
	loader.switch_to(&"testbench")
	var unfocused := loader.world.get_node("desk_slot_reading_room")
	check(str(unfocused.get_meta(&"agent_key", "")) == "term:local:one", "blur must not evict the desk occupant")
	loader.free()
	session.mirror.apply({"type":"world.snapshot", "rev":2, "machines":{}, "agents":{}})
	session.reduced_motion = false
