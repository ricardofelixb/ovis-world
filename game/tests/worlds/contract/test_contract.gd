extends "res://tests/case.gd"

const WorldContract = preload("res://core/world_contract.gd")
const SessionState = preload("res://core/session.gd")


func test_missing_anchors_are_named_and_shots_must_be_cameras() -> void:
	var world := Node3D.new()
	var group := Node3D.new()
	world.add_child(group)
	for anchor: String in ["arrival", "sound_zone_lobby", "desk_slot_", "shot_entry"]:
		var marker := Marker3D.new()
		marker.name = anchor
		group.add_child(marker)
	var board := Node.new()
	board.name = "board"
	group.add_child(board)
	var missing := WorldContract.validate(world)
	missing.sort()
	check(missing == PackedStringArray(["board", "desk_slot_*", "rack", "set_time_weather", "shot_*"]), str(missing))
	world.free()


func test_session_owns_the_view_and_only_emits_focus_changes() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := tree.root.get_node_or_null("Session") as SessionState
	check(session != null, "Session must be an autoload")
	if not session:
		return
	check(session.is_ancestor_of(session.terminal_view), "terminal view lives outside worlds")
	var changes: Array[String] = []
	var record := func(key: String) -> void: changes.append(key)
	session.focus_changed.connect(record)
	session.focus("term:sky:p")
	session.focus("term:sky:p")
	check(session.focused_agent_key == "term:sky:p", "focus uses the stable agent key")
	session.focus("")
	session.focus_changed.disconnect(record)
	check(changes == ["term:sky:p", ""], "no duplicate focus or observe request")
