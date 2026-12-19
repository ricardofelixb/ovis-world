extends "res://tests/case.gd"

const View = preload("res://core/terminal/terminal_view.gd")
const SeatedPanel = preload("res://core/terminal/seated_panel.gd")


func _dense_grid(view: View, cols := 200, rows := 120, seq := 1) -> void:
	var cells := []
	cells.resize(cols * rows)
	cells.fill({"text":"x", "width":1, "flags":0, "fg":null, "bg":null})
	view.receive({"type":"desk.terminal.grid", "seq":seq, "cols":cols, "rows":rows, "cells":cells,
		"cursor":{"visible":true, "x":cols - 1, "y":rows - 3}})


func _setup_panel(viewport_size := Vector2(1920, 1080)) -> Dictionary:
	var tree := Engine.get_main_loop() as SceneTree
	var holder := Node3D.new()
	tree.root.add_child(holder)
	var view := View.new()
	holder.add_child(view)
	var surface := MeshInstance3D.new()
	surface.mesh = QuadMesh.new()
	surface.position = Vector3(0, 0, -3)
	holder.add_child(surface)
	var camera := Camera3D.new()
	holder.add_child(camera)
	camera.make_current()
	view.mount(surface)
	var panel := SeatedPanel.new()
	holder.add_child(panel)
	panel.setup(view, 18)
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = viewport_size
	return {"holder":holder, "view":view, "surface":surface, "camera":camera, "panel":panel}


func test_open_from_monitor_normal_and_reduced_motion() -> void:
	var ctx := _setup_panel()
	var holder: Node3D = ctx.holder
	var view: View = ctx.view
	var surface: MeshInstance3D = ctx.surface
	var panel: SeatedPanel = ctx.panel
	_dense_grid(view)

	var mrect := view.monitor_rect()
	var dest := panel.target_rect()
	check(is_equal_approx(dest.size.x, roundf(1920.0 * 0.88)) and is_equal_approx(dest.size.y, roundf(1080.0 * 0.86)),
		"target_rect is ~88%% x ~86%% of viewport: %s" % dest)
	check(dest.get_center().distance_to(Vector2(960, 540)) <= 1.0, "target_rect is centered")

	panel.open_from_monitor(false)
	check(panel.visible and panel.is_active(), "open_from_monitor makes panel active and visible")
	check(panel.current_rect().is_equal_approx(mrect), "normal open starts at projected monitor_rect")
	check(panel.contains_point(dest.get_center()), "clicking destination rect while opening counts as inside")
	check(not panel.contains_point(Vector2(4, 4)), "clicking dimmed margin while opening counts as outside")
	panel.advance(0.15)
	var mid := panel.current_rect()
	check(mid.size.x > mrect.size.x and mid.size.x < dest.size.x, "mid-open rect interpolates from monitor to target")
	# Cubic ease-out at t=0.5 is 1 - 0.5^3 = 0.875 (> linear 0.5).
	var linear_w := lerpf(mrect.size.x, dest.size.x, 0.5)
	check(mid.size.x > linear_w, "open uses cubic ease-out")
	panel.advance(0.20)
	check(panel.current_rect().is_equal_approx(dest), "open settles cleanly at target_rect")

	# Fallback when monitor_rect is empty scales in from center.
	panel.close()
	surface.visible = false
	check(view.monitor_rect() == Rect2(), "hidden monitor has empty rect")
	panel.open_from_monitor(false)
	var fallback := panel.current_rect()
	check(fallback.has_area() and fallback.size.x < dest.size.x and fallback.get_center().distance_to(dest.get_center()) < 1.0,
		"empty monitor_rect falls back to slight scale-in from center")
	panel.advance(0.35)
	check(panel.current_rect().is_equal_approx(dest), "fallback open settles at target_rect")

	# Reduced motion places rect immediately and fades alpha over ~0.12s.
	panel.close()
	surface.visible = true
	panel.open_from_monitor(true)
	check(panel.current_rect().is_equal_approx(dest), "reduced motion places rect immediately")
	check(panel.panel_alpha() < 0.1, "reduced motion starts transparent")
	panel.advance(0.06)
	check(panel.panel_alpha() > 0.3 and panel.panel_alpha() < 0.8 and panel.current_rect().is_equal_approx(dest),
		"reduced motion crossfades alpha without moving rect")
	panel.advance(0.08)
	check(is_equal_approx(panel.panel_alpha(), 1.0), "reduced motion finishes at full opacity")
	holder.free()


func test_fold_to_monitor_tracks_live_rect_and_cleans_snapshot() -> void:
	var ctx := _setup_panel()
	var holder: Node3D = ctx.holder
	var view: View = ctx.view
	var camera: Camera3D = ctx.camera
	var panel: SeatedPanel = ctx.panel
	_dense_grid(view)

	panel.open_from_monitor(true)
	panel.advance(0.2)
	var dest := panel.target_rect()
	var fake := Image.create_empty(maxi(16, view.size.x), maxi(16, view.size.y), false, Image.FORMAT_RGBA8)
	fake.fill(Color("203040"))
	panel.capture_snapshot_from_image(fake)
	check(panel.has_snapshot(), "snapshot captured in memory before depart")

	panel.fold_to_monitor(false)
	view.clear()
	check(panel.visible and panel.is_folding() and not panel.is_active(), "panel enters folding state")
	check(panel.has_snapshot(), "snapshot survives view.clear during fold")
	# Simulate camera pulling back while folding.
	camera.position.z += 1.5
	var pulled := view.monitor_rect()
	panel.advance(0.13)
	var mid := panel.current_rect()
	check(mid.size.x < dest.size.x and mid.size.x > pulled.size.x, "fold interpolates toward live monitor_rect")
	panel.advance(0.20)
	check(not panel.visible and not panel.is_folding() and not panel.has_snapshot(),
		"fold finish hides panel and frees ephemeral snapshot immediately")

	# Reduced motion fades without scaling and cleans up snapshot on finish.
	camera.position = Vector3.ZERO
	_dense_grid(view, 200, 120, 2)
	panel.open_from_monitor(true)
	panel.advance(0.2)
	var fake2 := Image.create_empty(maxi(16, view.size.x), maxi(16, view.size.y), false, Image.FORMAT_RGBA8)
	panel.capture_snapshot_from_image(fake2)
	panel.fold_to_monitor(true)
	view.clear()
	panel.advance(0.06)
	check(panel.visible and panel.is_folding() and panel.current_rect().is_equal_approx(dest),
		"reduced motion fold does not scale rect")
	check(panel.panel_alpha() > 0.2 and panel.panel_alpha() < 0.8, "reduced motion fold fades alpha")
	panel.advance(0.08)
	check(not panel.visible and not panel.has_snapshot(), "reduced motion fold hides and frees snapshot")

	# Blur / immediate close clears snapshot and hides with zero animation mid-fold.
	_dense_grid(view, 200, 120, 3)
	panel.open_from_monitor(true)
	panel.advance(0.2)
	var fake3 := Image.create_empty(maxi(16, view.size.x), maxi(16, view.size.y), false, Image.FORMAT_RGBA8)
	panel.capture_snapshot_from_image(fake3)
	panel.fold_to_monitor(false)
	check(panel.is_folding() and panel.has_snapshot(), "mid-fold before blur")
	panel.close()
	check(not panel.visible and not panel.is_folding() and not panel.is_active() and not panel.has_snapshot(),
		"close() immediately hides and frees snapshot with zero animation")
	holder.free()


func test_suspend_and_yield_preserve_state_independently() -> void:
	var ctx := _setup_panel()
	var holder: Node3D = ctx.holder
	var view: View = ctx.view
	var panel: SeatedPanel = ctx.panel
	_dense_grid(view)

	panel.open_from_monitor(true)
	panel.advance(0.2)
	check(panel.visible and panel.is_active(), "panel starts visible")

	panel.suspend(true)
	check(not panel.visible and panel.is_active(), "suspend hides while remaining active")
	panel.suspend(false)
	check(panel.visible and panel.is_active(), "unsuspend restores visibility")

	panel.set_yielded(true)
	check(not panel.visible and panel.is_active(), "yielding to F11 hides panel")
	panel.suspend(true)
	panel.suspend(false)
	check(not panel.visible, "unsuspending while yielded to F11 keeps panel hidden")
	panel.set_yielded(false)
	check(panel.visible, "exiting F11 restores seated panel")

	var fake := Image.create_empty(maxi(16, view.size.x), maxi(16, view.size.y), false, Image.FORMAT_RGBA8)
	panel.capture_snapshot_from_image(fake)
	panel.fold_to_monitor(false)
	panel.suspend(true)
	check(not panel.visible and not panel.is_folding() and not panel.has_snapshot(),
		"suspending mid-fold immediately closes and clears snapshot")
	holder.free()


func test_navigation_zoom_fit_follow_and_hit_testing() -> void:
	var ctx := _setup_panel()
	var holder: Node3D = ctx.holder
	var view: View = ctx.view
	var panel: SeatedPanel = ctx.panel
	_dense_grid(view)

	var scrolled: Array[int] = []
	panel.scroll.connect(func(lines: int) -> void: scrolled.append(lines))
	panel.open_from_monitor(true)
	panel.advance(0.2)
	var dest := panel.target_rect()
	check(panel.contains_point(dest.get_center()), "center is inside panel")
	check(not panel.contains_point(Vector2(4, 4)), "outer dimmed margin is outside panel")
	check(panel.window.end == view.grid_size and panel.cell_width > 0.0, "panel frames bottom prompt")

	var initial_top := panel.window.position.y
	var wheel := InputEventMouseButton.new()
	wheel.pressed = true
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	check(panel.handle(wheel), "wheel up handled")
	check(panel.window.position.y == initial_top - 3 and scrolled.is_empty(), "wheel pans locally first")

	var page_up := InputEventKey.new()
	page_up.pressed = true
	page_up.shift_pressed = true
	page_up.keycode = KEY_PAGEUP
	while panel.window.position.y > 0:
		check(panel.handle(page_up), "Shift+PageUp handled")
	check(panel.handle(page_up) and not scrolled.is_empty() and scrolled[-1] > 0, "overflow emits remote scroll")

	var end_key := InputEventKey.new()
	end_key.pressed = true
	end_key.shift_pressed = true
	end_key.keycode = KEY_END
	check(panel.handle(end_key), "Shift+End handled")
	check(panel.window.end == view.grid_size and scrolled[-1] == 0, "Shift+End jumps back to live")

	var base_width := panel.cell_width
	wheel.ctrl_pressed = true
	check(panel.handle(wheel), "Ctrl+wheel zoom handled")
	check(panel.cell_width > base_width and panel.window.size.x < view.grid_size.x, "Ctrl+wheel zooms in")

	var fit_key := InputEventKey.new()
	fit_key.pressed = true
	fit_key.ctrl_pressed = true
	fit_key.keycode = KEY_0
	check(panel.handle(fit_key), "Ctrl+0 fit handled")
	check(panel.window.size == view.grid_size, "Ctrl+0 fits whole grid")
	check(panel.handle(fit_key), "second Ctrl+0 leaves fit")
	check(is_equal_approx(panel.cell_width, base_width), "leaving fit restores baseline pitch")
	holder.free()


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
