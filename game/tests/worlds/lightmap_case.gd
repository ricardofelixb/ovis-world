extends "res://tests/case.gd"


func check_lightmap_bakes(world: String) -> void:
	var room := (load("res://worlds/%s/%s.tscn" % [world, world]) as PackedScene).instantiate() as Node3D
	var gi := room.get_node("NightGI") as LightmapGI
	check(gi != null and gi.light_data != null, world + " NightGI mounts night.lmbake")

	var uids: Dictionary[int, String] = {}
	for name: String in ["night", "day"]:
		var path := "res://worlds/%s/%s.lmbake" % [world, name]
		check(ResourceLoader.exists(path), "Lightmap bake exists: %s" % path)
		var deps := ResourceLoader.get_dependencies(path)
		check(deps.is_empty(), "%s has zero external dependencies: %s" % [path, deps])
		var bake := load(path) as LightmapGIData
		check(bake != null, "%s loads as LightmapGIData" % path)
		if bake:
			check(bake.get_user_count() > 0, "%s has baked mesh users" % path)
			check(not bake.lightmap_textures.is_empty(), "%s has embedded lightmap_textures" % path)
			if name == "day":
				check(not bake.shadowmask_textures.is_empty(), "day.lmbake has embedded shadowmask_textures")
			# Headless Godot drops probe data. With a renderer, catch collapsed
			# probes before they overlight the dynamic cushions in both lounges.
			if DisplayServer.get_name() != "headless":
				var points := RenderingServer.lightmap_get_probe_capture_points(bake.get_rid())
				var lighting := room.get_node("Lighting") as Node3D
				var to_gi := gi.transform.affine_inverse() * lighting.transform
				for probe in lighting.get_children():
					if probe is LightmapProbe:
						var expected := to_gi * (probe as LightmapProbe).position
						check(points.count(expected) == 1, "%s %s has one probe at %s" % [world, name, probe.name])
			for idx in bake.get_user_count():
				var up := bake.get_user_path(idx)
				check(gi.get_node_or_null(up) is MeshInstance3D, "%s user path valid: %s" % [name, up])
		if FileAccess.file_exists("res://.godot/uid_cache.bin") or not OS.has_feature("editor"):
			var uid := ResourceLoader.get_resource_uid(path)
			check(uid != ResourceUID.INVALID_ID and not uids.has(uid), "Unique valid UID for %s" % name)
			uids[uid] = name

	room.free()
