extends "res://tests/case.gd"

const WorldContract = preload("res://core/world_contract.gd")


func test_all_world_scenes_implement_the_contract() -> void:
	var tested := PackedStringArray()
	for id: String in DirAccess.get_directories_at("res://worlds"):
		var path := "res://worlds/%s/%s.tscn" % [id, id]
		if not FileAccess.file_exists(path):
			continue
		var start := Time.get_ticks_msec()
		var scene := load(path) as PackedScene
		var world := scene.instantiate() as Node3D
		var missing := WorldContract.validate(world)
		check(missing.is_empty(), "%s missing %s" % [id, missing])
		if id == "testbench":
			var elapsed := Time.get_ticks_msec() - start
			check(elapsed < 1000, "Test Bench load took %d ms" % elapsed)
			var light := world.find_child("Sun") as DirectionalLight3D
			var daylight := light.light_energy
			world.call(&"set_time_weather", 23.0, &"rain")
			check(light.light_energy > 0 and light.light_energy < daylight, "night stays lit")
		world.free()
		tested.append(id)
	check(tested.has("testbench"), "Test Bench world is required")
