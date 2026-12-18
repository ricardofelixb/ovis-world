extends SceneTree


func _initialize() -> void:
	var scene := load("res://decor/district/district.tscn") as PackedScene
	if not scene:
		quit(1)
		return
	var first := scene.instantiate() as Node3D
	var second := scene.instantiate() as Node3D
	root.add_child.call_deferred(first)
	root.add_child.call_deferred(second)
	await process_frame
	await process_frame
	var valid := first.get_child_count() > 0 and first.get_child_count() == second.get_child_count()
	for setting: StringName in [&"set_hour", &"set_rain", &"set_reduced_motion"]:
		valid = valid and first.has_method(setting)
	if valid:
		first.call(&"set_hour", 13.0)
		first.call(&"set_rain", 1.0)
		first.call(&"set_reduced_motion", true)
	if RenderingServer.get_rendering_device() == null:
		push_error("Use Forward+ with a GPU. The dummy renderer discards MultiMesh transforms.")
		quit(1)
		return
	var approaches: Array[AABB] = []
	for x: int in [-1728, -1216, -704, -64, 448, 1088, 1728]:
		for bank: int in [-576, -320]:
			approaches.append(AABB(Vector3(x - 9, -159.8, bank - 24), Vector3(18, 6, 48)))
	var total := 0
	for child: Node in first.get_children():
		var batch := child as MultiMeshInstance3D
		var other := second.get_child(child.get_index()) as MultiMeshInstance3D
		if not batch or not other or not batch.multimesh or not other.multimesh:
			valid = false
			break
		valid = valid and batch.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		valid = valid and batch.material_override != other.material_override
		var mesh := batch.multimesh
		valid = valid and mesh.buffer == other.multimesh.buffer
		total += mesh.instance_count
		for i: int in mesh.instance_count:
			var bounds := batch.transform * mesh.get_instance_transform(i) * mesh.mesh.get_aabb()
			for approach: AABB in approaches:
				if bounds.intersects(approach):
					push_error("Blocked approach: ", bounds)
					valid = false
			if bounds.intersects(AABB(Vector3(-45, -200, -45), Vector3(90, 800, 90))):
				push_error("Clearance: ", bounds)
				valid = false
	print(total, " instances in ", first.get_child_count(), " batches; valid: ", valid)
	quit(0 if valid else 1)
