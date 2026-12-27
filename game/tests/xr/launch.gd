extends RefCounted

# Substitute only the engine startup and process launcher, not the view, room or Session.
class Launch extends "res://main.gd":
	var available := true
	var starts := 0
	var lines: Array[String] = []

	# Exercise the camera hook between the real frame signals. Zero simulates
	# shouldRender=false: other viewports finish but the eye callback never runs.
	func draw_frame(views := 2) -> void:
		RenderingServer.frame_pre_draw.emit()
		var compositor := _loader.rig.eye.compositor
		if views > 0 and compositor:
			var draw := compositor.compositor_effects[0] as StereoDraw
			draw.record(views)
		RenderingServer.frame_post_draw.emit()

	func _route_marker(line: String) -> void:
		lines.append(line)
		print(line)

	func _open_xr() -> bool:
		return available

	func _start_host(_session: SessionState) -> void:
		starts += 1


static func launch(path: String, runtime := true) -> Launch:
	var scene := preload("res://main.tscn").instantiate()
	scene.set_script(Launch)
	var app := scene as Launch
	app.xr_path = path
	app.available = runtime
	(Engine.get_main_loop() as SceneTree).root.add_child(app)
	return app
