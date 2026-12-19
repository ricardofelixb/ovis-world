extends "res://tests/case.gd"

const View = preload("res://core/terminal/terminal_view.gd")


func test_monitor_rect_projects_surface_and_rejects_invalid_or_behind_camera() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var holder := Node3D.new()
	tree.root.add_child(holder)
	var view := View.new()
	holder.add_child(view)
	check(view.monitor_rect() == Rect2(), "unmounted view has empty monitor_rect")

	var surface := MeshInstance3D.new()
	surface.mesh = QuadMesh.new()
	surface.position = Vector3(0, 0, -3)
	holder.add_child(surface)
	view.mount(surface)
	check(view.monitor_rect() == Rect2(), "no active camera yields empty monitor_rect")

	var camera := Camera3D.new()
	holder.add_child(camera)
	camera.make_current()
	var rect := view.monitor_rect()
	var center := camera.unproject_position(surface.global_position)
	check(rect.has_area(), "visible quad in front of camera projects to non-empty rect: %s" % rect)
	check(rect.has_point(center), "projected rect contains surface center")
	check(rect.get_center().distance_to(center) < 2.0, "centered quad projects symmetrically around center")

	surface.visible = false
	check(view.monitor_rect() == Rect2(), "hidden surface yields empty monitor_rect")
	surface.visible = true

	surface.position = Vector3(0, 0, 3)
	check(view.monitor_rect() == Rect2(), "surface behind camera yields empty monitor_rect")

	surface.position = Vector3(0, 0, -3)
	surface.mesh = null
	check(view.monitor_rect() == Rect2(), "surface without mesh yields empty monitor_rect")

	holder.free()
