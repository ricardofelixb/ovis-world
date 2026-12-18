extends "res://tests/case.gd"

const Binder = preload("res://core/presentation/desk_binder.gd")
const SessionState = preload("res://core/session.gd")
const Room = preload("res://worlds/testbench/testbench.tscn")


func test_call_persists_by_key_without_starting_focus() -> void:
	var path := "user://test-%s.cfg" % OS.get_process_id()
	var key := "conv:remote:same"
	for restart: bool in [false, true]:
		var session := SessionState.new()
		var room := Room.instantiate() as Node3D
		(Engine.get_main_loop() as SceneTree).root.add_child(room)
		var binder := Binder.new()
		room.add_child(binder)
		binder.mount(session, room, path)
		var agents := {"conv:local:same": {"label":"One", "machineId":"local"},
			key: {"label":"Two", "machineId":"remote", "paneId":"new" if restart else "old"}}
		session.mirror.apply({"type":"world.snapshot", "rev":1, "agents":agents, "machines":{}})
		if not restart:
			check(session.desk_agent_key == "conv:local:same", "place first occupant")
			binder.bind(&"desk_slot_reading_room", key)
		binder.bind(&"desk_slot_reading_room", "absent")
		check(session.focused_agent_key == "", "a call or restart must never start a watch")
		check(str(room.get_node("desk_slot_reading_room").get_meta(&"agent_key")) == key, "restore by key, not pane")
		room.free()
		session.free()
	DirAccess.remove_absolute(path)
