extends SceneTree

# Render only inside the isolated compositor. Keep captures in the import cache.
const Fixture = preload("test_reader.gd")
var scene := Fixture.new()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	scene._start(true)
	scene.office.controls.process_mode = Node.PROCESS_MODE_DISABLED
	scene.eye.make_current()
	scene.eye.fov = 65
	var binder := scene.office.loader.binder
	binder.prepare_lounge()
	for pose: String in ["desk", "guest", "laptop"]:
		if pose == "guest":
			scene._guest()
		else:
			if pose == "laptop":
				scene.check(binder.move_lead("a", 14, RID()), "move to lounge")
				binder._process(0)
			var ray := scene._point("a")
			var screen := binder.desk_for_agent("a").get_node("monitor_surface") as MeshInstance3D
			scene.eye.look_at(screen.global_position)
			scene.reader.aim(ray)
			await _capture(pose + "-aim")
			scene.check(scene._select(ray), "select " + pose)
		scene._grid("a")
		await _compare(pose)
		scene.reader.release()
	scene.office._teardown()
	quit(1 if scene.failures else 0)


func _compare(pose: String) -> void:
	var head := scene.eye.global_transform
	for enlarged: bool in [false, true]:
		scene.reader.enlarge(enlarged)
		if enlarged:
			scene.reader.zoom(4)
		for side: int in [-1, 1]:
			scene.eye.global_position = head.origin + head.basis.x * side * 0.032
			await _capture("%s-%s-%d" % [pose, "panel" if enlarged else "display", side])
			scene.check(scene.reader.validate() and scene.reader.panel.visible == enlarged, pose)
		scene.eye.global_transform = head


func _capture(label: String) -> void:
	for frame in 10:
		await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	var path := "res://.godot/xr-%s.png" % label
	scene.check(image.get_size() == Vector2i(1280, 720) and image.save_png(path) == OK, path)
	print(path)
