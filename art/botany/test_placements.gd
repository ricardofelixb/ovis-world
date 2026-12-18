extends SceneTree


func _initialize() -> void:
	var heights := {"olive": 2.35, "monstera": 1.15}
	for species: String in heights:
		var scene := load("res://decor/botany/%s.tscn" % species) as PackedScene
		if not scene:
			quit(1)
			return
		var plant := scene.instantiate() as MeshInstance3D
		var copy := scene.instantiate() as MeshInstance3D
		if not plant or not plant.mesh or not copy:
			quit(1)
			return
		var bounds := plant.transform * plant.get_aabb()
		print(species, " ", bounds)
		var valid := plant.mesh == copy.mesh
		valid = valid and absf(bounds.position.y) < 0.001
		valid = valid and absf(bounds.end.y - heights[species]) < 0.04
		var foot := AABB()
		for vertex: Vector3 in plant.mesh.get_faces():
			var point := plant.transform * vertex
			if point.y < 0.001:
				foot = foot.expand(point)
		valid = valid and foot.size.x > 0.15 and foot.size.z > 0.15
		valid = valid and foot.get_center().length() < 0.002
		plant.free()
		copy.free()
		if not valid:
			quit(1)
			return
	quit()
