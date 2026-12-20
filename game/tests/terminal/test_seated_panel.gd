extends "res://tests/case.gd"

const View = preload("res://core/terminal/terminal_view.gd")
const Fullscreen = preload("res://core/terminal/fullscreen.gd")
const SeatedPanel = preload("res://core/terminal/seated_panel.gd")


func _dense_grid(view: View, cols := 200, rows := 120, seq := 1, fixed := false) -> void:
	var cells := []
	cells.resize(cols * rows)
	cells.fill({"text":"x", "width":1, "flags":0, "fg":null, "bg":null})
	var frame := {"type":"desk.terminal.grid", "seq":seq, "cols":cols, "rows":rows, "cells":cells,
		"cursor":{"visible":true, "x":cols - 1, "y":rows - 3}}
	if fixed:
		frame.fixed = true
	view.receive(frame)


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
	check(is_equal_approx(dest.size.x, roundf(1920.0 * 0.94)) and is_equal_approx(dest.size.y, roundf(1080.0 * 0.92)),
		"target_rect is ~94%% x ~92%% of viewport: %s" % dest)
	check(is_equal_approx(SeatedPanel.SCRIM_ALPHA, 0.78), "scrim cleanly grounds the room")
	check(dest.get_center().distance_to(Vector2(960, 540)) <= 1.0, "target_rect is centered")

	panel.open_from_monitor(false)
	check(panel.visible and panel.is_active(), "open_from_monitor makes panel active and visible")
	check(panel.current_rect().is_equal_approx(mrect), "normal open starts at projected monitor_rect")
	check(panel.contains_point(dest.get_center()), "clicking destination rect while opening counts as inside")
	check(not panel.contains_point(Vector2(4, 4)), "clicking dimmed margin while opening counts as outside")
	check(is_equal_approx(SeatedPanel.OPEN_SECONDS, 0.16) and is_equal_approx(SeatedPanel.FOLD_SECONDS, 0.14)
		and is_equal_approx(SeatedPanel.REDUCED_SECONDS, 0.07), "open and fold stay brisk on frequent desk switches")
	panel.advance(0.08)
	var mid := panel.current_rect()
	check(mid.size.x > mrect.size.x and mid.size.x < dest.size.x, "mid-open rect interpolates from monitor to target")
	# Cubic ease-out at t=0.5 is 1 - 0.5^3 = 0.875 (> linear 0.5).
	var linear_w := lerpf(mrect.size.x, dest.size.x, 0.5)
	check(mid.size.x > linear_w, "open uses cubic ease-out")
	panel.advance(0.10)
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
	panel.advance(0.035)
	check(panel.panel_alpha() > 0.3 and panel.panel_alpha() < 0.8 and panel.current_rect().is_equal_approx(dest),
		"reduced motion crossfades alpha without moving rect")
	panel.advance(0.05)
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
	panel.fold_to_monitor(false)
	check(panel.has_snapshot(), "fold snapshots the visible rows before depart")
	view.clear()
	check(panel.visible and panel.is_folding() and not panel.is_active(), "panel enters folding state")
	check(panel.has_snapshot(), "snapshot survives view.clear during fold")
	# Simulate camera pulling back while folding.
	camera.position.z += 1.5
	var pulled := view.monitor_rect()
	panel.advance(0.07)
	var mid := panel.current_rect()
	check(mid.size.x < dest.size.x and mid.size.x > pulled.size.x, "fold interpolates toward live monitor_rect")
	panel.advance(0.10)
	check(not panel.visible and not panel.is_folding() and not panel.has_snapshot(),
		"fold finish hides panel and frees ephemeral snapshot immediately")

	# Reduced motion fades without scaling and cleans up snapshot on finish.
	camera.position = Vector3.ZERO
	_dense_grid(view, 200, 120, 2)
	panel.open_from_monitor(true)
	panel.advance(0.2)
	panel.fold_to_monitor(true)
	view.clear()
	panel.advance(0.035)
	check(panel.visible and panel.is_folding() and panel.current_rect().is_equal_approx(dest),
		"reduced motion fold does not scale rect")
	check(panel.panel_alpha() > 0.2 and panel.panel_alpha() < 0.8, "reduced motion fold fades alpha")
	panel.advance(0.05)
	check(not panel.visible and not panel.has_snapshot(), "reduced motion fold hides and frees snapshot")

	# Blur / immediate close clears snapshot and hides with zero animation mid-fold.
	_dense_grid(view, 200, 120, 3)
	panel.open_from_monitor(true)
	panel.advance(0.2)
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


func test_monitor_obscured_blanks_surface_and_restores_live_or_idle() -> void:
	var ctx := _setup_panel()
	var holder: Node3D = ctx.holder
	var view: View = ctx.view
	var surface: MeshInstance3D = ctx.surface
	var idle := StandardMaterial3D.new()
	var dummy := MeshInstance3D.new()
	view.mount(dummy)
	surface.material_override = idle
	view.mount(surface)
	dummy.free()

	_dense_grid(view, 140, 50, 1)
	var live := surface.material_override as StandardMaterial3D
	check(live != null and live.albedo_texture == view.get_texture(), "live monitor renders terminal texture")

	view.set_monitor_obscured(true)
	var blank := surface.material_override as StandardMaterial3D
	check(blank != null and blank != idle and blank != live and blank.albedo_texture == null,
		"obscured monitor applies dedicated solid material without duplicate text")
	check(blank.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED and blank.albedo_color == view.paper,
		"blank material is unshaded and synced to terminal paper color")

	# Incoming grids, row patches, and notices never leak live text while obscured.
	view.receive({"type":"desk.terminal.grid", "seq":2, "cols":140, "rows":50,
		"defaults":{"fg":0xffffff, "bg":0x203040, "cursor":0xffffff},
		"runs":[[[0, "hi"]]], "cursor":{"visible":true, "x":2, "y":0}})
	check(surface.material_override == blank and blank.albedo_color == Color.hex(0x203040ff),
		"grid update keeps monitor obscured and syncs paper color")
	view.receive({"type":"desk.terminal.rows", "seq":3, "cols":140,
		"rows":[{"index":0, "runs":[[0, "yo"]]}], "cursor":{"visible":true, "x":2, "y":0}})
	check(surface.material_override == blank, "row patch keeps monitor obscured")
	view.receive({"type":"desk.terminal.status", "message":"Waiting for terminal output"})
	check(surface.material_override == blank, "status notice keeps monitor obscured")

	# Unobscuring restores live glass when content is present.
	_dense_grid(view, 140, 50, 4)
	check(surface.material_override == blank, "grid after status stays obscured")
	view.set_monitor_obscured(false)
	check(surface.material_override == live, "unobscuring restores live monitor glass")

	# Clearing (depart/blur) resets obscured state and restores idle material.
	view.set_monitor_obscured(true)
	check(surface.material_override == blank, "re-obscured before depart")
	view.clear()
	check(surface.material_override == idle, "clear restores idle monitor material")
	_dense_grid(view, 80, 24, 1)
	check(surface.material_override == live, "new grid after clear paints live glass because _obscured reset")
	holder.free()


func test_auto_fit_shows_full_readable_grid_without_cropping_bottom_row() -> void:
	var ctx := _setup_panel(Vector2(1920, 1080))
	var holder: Node3D = ctx.holder
	var view: View = ctx.view
	var panel: SeatedPanel = ctx.panel

	# Typical desktop harness TUI grids (140x50, 160x60) fit all rows cleanly by default.
	_dense_grid(view, 140, 50, 1)
	panel.open_from_monitor(true)
	panel.advance(0.2)
	check(panel.window == Rect2i(0, 0, 140, 50), "140x50 fits all rows without cropping bottom composer: %s" % panel.window)
	check(panel.cell_width >= SeatedPanel.MIN_FIT_CELL_WIDTH, "140x50 auto-fit stays readable: %.2f" % panel.cell_width)
	var auto_w := panel.cell_width

	# Ctrl+wheel zooms in (cropping rows), zooming back out restores full-grid fit.
	var wheel := InputEventMouseButton.new()
	wheel.pressed = true
	wheel.ctrl_pressed = true
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	check(panel.handle(wheel), "Ctrl+wheel zoom in handled")
	check(panel.cell_width > auto_w and panel.window.size.y < 50, "Ctrl+wheel zooms in from auto-fit")
	wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	check(panel.handle(wheel), "Ctrl+wheel zoom back out handled")
	check(panel.window == Rect2i(0, 0, 140, 50) and is_equal_approx(panel.cell_width, auto_w),
		"zooming back to 0 restores full-grid auto-fit")

	# Ctrl+0 toggles between full-grid fit and standard readable pitch.
	var fit_key := InputEventKey.new()
	fit_key.pressed = true
	fit_key.ctrl_pressed = true
	fit_key.keycode = KEY_0
	check(panel.handle(fit_key), "Ctrl+0 toggles out of auto-fit")
	check(panel.window.size.y < 50 and panel.cell_width > auto_w, "leaving auto-fit restores standard pitch")
	check(panel.handle(fit_key), "second Ctrl+0 returns to full-grid fit")
	check(panel.window == Rect2i(0, 0, 140, 50), "second Ctrl+0 fits all rows again")

	# 160x60 also auto-fits cleanly.
	_dense_grid(view, 160, 60, 2)
	check(panel.window == Rect2i(0, 0, 160, 60), "160x60 fits all rows cleanly: %s" % panel.window)

	# Ultra-tall 200x120 falls back to readable cropped pitch instead of microscopic glyphs.
	_dense_grid(view, 200, 120, 3)
	check(panel.window.size.y < 120 and panel.window.end == Vector2i(200, 120),
		"ultra-tall 200x120 keeps readable cropped pitch at bottom: %s" % panel.window)
	holder.free()


func test_cell_at_maps_points_and_clamps_to_rendered_crop() -> void:
	var ctx := _setup_panel(Vector2(1920, 1080))
	var holder: Node3D = ctx.holder
	var view: View = ctx.view
	var panel: SeatedPanel = ctx.panel
	_dense_grid(view, 100, 40, 1)
	panel.open_from_monitor(true)
	panel.advance(0.2)

	var center := panel.target_rect().get_center()
	var mid := panel.cell_at(center)
	check(mid.x >= 48 and mid.x <= 51 and mid.y >= 19 and mid.y <= 20, "center maps to middle cell: %s" % mid)
	check(panel.cell_at(Vector2(-50, -50)) == Vector2i(0, 0), "top-left clamps to (0, 0)")
	check(panel.cell_at(Vector2(5000, 5000)) == Vector2i(99, 39), "bottom-right clamps to (cols-1, rows-1)")

	var full := Fullscreen.new()
	holder.add_child(full)
	full.setup(view, 18)
	full.set_anchors_preset(Control.PRESET_TOP_LEFT)
	full.size = Vector2(1920, 1080)
	full.toggle()
	var fmid := full.cell_at(Vector2(960, (1080 - 36) * 0.5))
	check(fmid.x >= 48 and fmid.x <= 51 and fmid.y >= 18 and fmid.y <= 21, "fullscreen center maps to middle cell: %s" % fmid)
	check(full.cell_at(Vector2(-10, -10)) == full.window.position, "fullscreen top-left clamps to crop origin")
	check(full.cell_at(Vector2(5000, 5000)) == Vector2i(99, 39), "fullscreen bottom-right clamps cleanly")
	holder.free()


func test_target_grid_computes_cols_rows_and_clamps_bounds() -> void:
	check(SeatedPanel.target_grid(Vector2.ZERO, 16) == Vector2i.ZERO, "zero area yields zero grid")
	check(SeatedPanel.target_grid(Vector2(1781, 970), 0) == Vector2i.ZERO, "zero font size yields zero grid")
	check(SeatedPanel.target_grid(Vector2(1781, 970), 16) == Vector2i(195, 53), "16px font snaps to 9px cell pitch on 1920x1080 seated inner area")
	check(SeatedPanel.target_grid(Vector2(1781, 970), 24) == Vector2i(125, 34), "24px font yields <140 cols cleanly")
	check(SeatedPanel.target_grid(Vector2(1781, 970), 28) == Vector2i(109, 30), "28px font yields large readable grid")
	check(SeatedPanel.target_grid(Vector2(200, 100), 28) == Vector2i(40, 12), "tiny area clamps to 40x12 minimum")
	var huge := SeatedPanel.target_grid(Vector2(10000, 10000), 12)
	check(huge.x == 500 and huge.y == 100 and huge.x * huge.y <= 50000,
		"huge area caps cols at 500 and total cells at 50000: %s" % huge)

	var ctx := _setup_panel(Vector2(1920, 1080))
	var holder: Node3D = ctx.holder
	var panel: SeatedPanel = ctx.panel
	check(panel.desired_grid(24) == Vector2i(125, 34), "desired_grid uses seated inner area")
	# Integer cell snapping should fill at least 97% of the inner area at 16px.
	var grid16 := panel.desired_grid(16)
	var inner := panel.content_area()
	var cw16 := SeatedPanel.fit_cell_width(inner, grid16)
	var snapped := floorf(cw16 + 0.001)
	check((grid16.x + 2) * snapped >= inner.x * 0.97 and grid16.y * snapped * 2.0 >= inner.y * 0.97,
		"16px requested grid fills seated area after pixel snapping: %.0fx%.0f of %.0fx%.0f" % [
			(grid16.x + 2) * snapped, grid16.y * snapped * 2.0, inner.x, inner.y])
	holder.free()


func test_requested_grid_renders_edge_to_edge_even_below_140_cols_while_preserving_zoom_and_fallback() -> void:
	var ctx := _setup_panel(Vector2(1920, 1080))
	var holder: Node3D = ctx.holder
	var view: View = ctx.view
	var panel: SeatedPanel = ctx.panel

	var wanted := panel.desired_grid(24)
	check(wanted == Vector2i(125, 34), "expected 125x34 grid at 24px font")
	_dense_grid(view, wanted.x, wanted.y, 1)
	panel.open_from_monitor(true)
	panel.advance(0.2)

	# Without a matching requested grid (observe-only / helper), 140-col floor limits pitch.
	var unresized_cw := panel.cell_width
	check(unresized_cw < 13.0, "unrequested <140-col grid keeps 140-col floor: %.2f" % unresized_cw)

	# Once our requested grid is adopted, render edge-to-edge with fit_all = true.
	panel.set_requested_grid(wanted)
	var area := panel.content_area()
	var expected_fit_cw := minf(area.x / (wanted.x + 2), area.y / (wanted.y * 2))
	check(panel.window == Rect2i(Vector2i.ZERO, wanted), "adopted requested grid shows all rows and cols")
	check(is_equal_approx(panel.cell_width, expected_fit_cw) and panel.cell_width > 14.0,
		"adopted <140-col grid fills edge-to-edge: %.2f vs %.2f" % [panel.cell_width, expected_fit_cw])

	# Ctrl+wheel zoom still works and zooming back to 0 restores edge-to-edge fit.
	var wheel := InputEventMouseButton.new()
	wheel.pressed = true
	wheel.ctrl_pressed = true
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	check(panel.handle(wheel), "Ctrl+wheel zoom in handled")
	check(panel.cell_width > expected_fit_cw, "Ctrl+wheel zooms larger than adopted fit")
	wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	check(panel.handle(wheel), "Ctrl+wheel zoom back out handled")
	check(is_equal_approx(panel.cell_width, expected_fit_cw), "zooming back to 0 restores edge-to-edge fit")

	# Ctrl+0 toggles out of fit to standard framing pitch and back.
	var fit_key := InputEventKey.new()
	fit_key.pressed = true
	fit_key.ctrl_pressed = true
	fit_key.keycode = KEY_0
	check(panel.handle(fit_key), "Ctrl+0 leaves adopted edge-to-edge fit")
	check(is_equal_approx(panel.cell_width, unresized_cw), "leaving fit restores 140-col baseline pitch")
	check(panel.handle(fit_key), "second Ctrl+0 returns to adopted edge-to-edge fit")
	check(is_equal_approx(panel.cell_width, expected_fit_cw), "second Ctrl+0 restores edge-to-edge fit")

	# Fixed geometry overrides the request even when its dimensions happen to match.
	_dense_grid(view, wanted.x, wanted.y, 2, true)
	check(is_equal_approx(panel.cell_width, unresized_cw), "matching fixed grid uses normal framing")
	_dense_grid(view, 80, 24, 3, true)
	check(panel.cell_width < 13.0 and panel.window == Rect2i(0, 0, 80, 24),
		"non-matching fixed grid uses normal framing: %.2f" % panel.cell_width)
	_dense_grid(view, 80, 24, 4)
	check(is_equal_approx(panel.cell_width, expected_fit_cw), "resizable geometry restores requested pitch")
	holder.free()


func _cell_point(overlay: Fullscreen, view: View, area: Rect2, cell: Vector2i) -> Vector2:
	var win: Rect2i = overlay.window
	var cells := Fullscreen.crop_cells(view, overlay._overlay, overlay.cell_width, area)
	return cells.position + Vector2(cell.x - win.position.x + 0.5, cell.y - win.position.y + 0.5) * cells.size


func test_links_hit_testing_hover_reset_click_and_dismiss_precedence() -> void:
	var ctx := _setup_panel(Vector2(1920, 1080))
	var holder: Node3D = ctx.holder
	var view: View = ctx.view
	var panel: SeatedPanel = ctx.panel

	var rows_runs: Array = []
	var rows_links: Array = []
	rows_runs.resize(40)
	rows_links.resize(40)
	rows_runs.fill([])
	rows_links.fill([])
	var wrapped := "https://example.com/wrapped/link"
	rows_runs[0] = [[0, "edge"], [80, "https://top.example"]]
	rows_links[0] = [[0, 4, "https://edge.example"], [80, 100, "https://top.example"]]
	rows_runs[10] = [[90, "https://ex"]]
	rows_links[10] = [[90, 100, wrapped]]
	rows_runs[11] = [[0, "ample.com/wrapped/link"]]
	rows_links[11] = [[0, 22, wrapped]]
	view.receive({"v":1, "type":"desk.terminal.grid", "seq":1, "cols":100, "rows":40,
		"runs":rows_runs, "links":rows_links, "cursor":{"visible":false}})

	panel.open_from_monitor(true)
	panel.advance(0.2)

	# Out-of-bounds points return (-1, -1) instead of clamping to edge links at (0, 0).
	check(panel.cell_hit(Vector2(-50, -50)) == Vector2i(-1, -1), "out-of-bounds top-left does not clamp")
	check(panel.cell_hit(Vector2(5000, 5000)) == Vector2i(-1, -1), "out-of-bounds bottom-right does not clamp")
	check(panel.cell_hit(Vector2(4, 4)) == Vector2i(-1, -1), "dimmed margin returns (-1, -1)")
	check(panel.cell_at(Vector2(-50, -50)) == Vector2i(0, 0), "cell_at still clamps for wheel handling")

	var opened: Array[String] = []
	panel.open_url = func(url: String) -> void: opened.append(url)

	var inner := panel._inner_rect(panel.target_rect())
	var wrap_pt := _cell_point(panel, view, inner, Vector2i(5, 11))
	check(panel.cell_hit(wrap_pt) == Vector2i(5, 11), "cell_hit maps wrapped link cell accurately")

	# Hovering a wrapped segment highlights all segments and sets cursor state.
	var motion := InputEventMouseMotion.new()
	motion.position = wrap_pt
	check(not panel.handle(motion), "mouse motion is not consumed")
	check(str(panel._hovered_link.get("url", "")) == wrapped, "hover sets wrapped link URL")
	var hspans: Array = panel._hovered_link.get("spans", [])
	check(hspans.size() == 2 and panel._cursor_is_hand, "hover groups wrapped spans and activates pointing hand")

	# Leaving link clears hover and resets cursor.
	motion.position = _cell_point(panel, view, inner, Vector2i(50, 20))
	panel.handle(motion)
	check(panel._hovered_link.is_empty() and not panel._cursor_is_hand, "leaving link clears hover and cursor")

	# Hover clears on suspend, yield, fold, and close.
	motion.position = wrap_pt
	panel.handle(motion)
	panel.suspend(true)
	check(panel._hovered_link.is_empty() and not panel._cursor_is_hand, "suspend clears hover and cursor")
	panel.suspend(false)
	panel.handle(motion)
	panel.set_yielded(true)
	check(panel._hovered_link.is_empty() and not panel._cursor_is_hand, "yield clears hover and cursor")
	panel.set_yielded(false)
	panel.handle(motion)
	panel.fold_to_monitor(true)
	check(panel._hovered_link.is_empty() and not panel._cursor_is_hand, "fold clears hover and cursor")
	panel.close()

	# Re-open and verify plain left-click opens URL, while modified click does not.
	panel.open_from_monitor(true)
	panel.advance(0.2)
	var click := InputEventMouseButton.new()
	click.pressed = true
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = wrap_pt
	click.shift_pressed = true
	check(not panel.handle(click) and opened.is_empty(), "Shift+left-click does not open link")
	click.shift_pressed = false
	check(panel.handle(click) and opened.is_empty(), "plain left-press on a link waits for release")
	click.pressed = false
	check(panel.handle(click) and opened == [wrapped], "plain left-click opens safe URL on release and consumes event")
	click.pressed = true

	# Out-of-bounds click never opens edge link at (0, 0).
	click.position = Vector2(4, 4)
	check(not panel.handle(click) and opened.size() == 1, "margin click does not trigger edge link")

	# Dismiss button takes precedence over an overlapping link for hover and click.
	panel.dismiss_enabled = true
	var drect := panel.dismiss_rect()
	var dismiss_cell := panel.cell_hit(drect.get_center())
	if dismiss_cell.x >= 0 and dismiss_cell.y >= 0:
		view._row_links[dismiss_cell.y].append({"start": dismiss_cell.x, "end": mini(dismiss_cell.x + 2, 100), "url": "https://under-dismiss.example"})
	else:
		# Also verify with a link covering the entire top row.
		view._row_links[0] = [{"start": 0, "end": 100, "url": "https://under-dismiss.example"}]
	var dismissed: Array[int] = [0]
	panel.dismiss_requested.connect(func() -> void: dismissed[0] += 1)
	motion.position = drect.get_center()
	panel.handle(motion)
	check(panel._dismiss_hovered and panel._hovered_link.is_empty() and not panel._cursor_is_hand,
		"dismiss hover suppresses underlying link hover")
	click.position = drect.get_center()
	check(panel.handle(click) and dismissed[0] == 1 and opened.size() == 1,
		"dismiss click takes precedence over overlapping link")

	# Unsafe URL manually injected into _row_links is rejected by defense-in-depth check.
	view._row_links[20] = [{"start": 10, "end": 20, "url": "javascript:alert(1)"}]
	click.position = _cell_point(panel, view, inner, Vector2i(12, 20))
	check(not panel.handle(click) and opened.size() == 1, "unsafe scheme is never opened")

	# Fullscreen overlay hover, plain click, and close reset.
	var full := Fullscreen.new()
	holder.add_child(full)
	full.setup(view, 18)
	full.set_anchors_preset(Control.PRESET_TOP_LEFT)
	full.size = Vector2(1920, 1080)
	full.open_url = func(url: String) -> void: opened.append(url)
	full.toggle()
	var farea := Rect2(Vector2.ZERO, full.size - Vector2(0, full._footer))
	var fpt := _cell_point(full, view, farea, Vector2i(5, 11))
	check(full.cell_hit(Vector2(-10, -10)) == Vector2i(-1, -1), "fullscreen out-of-bounds returns (-1, -1)")
	motion.position = fpt
	full.handle(motion)
	check(str(full._hovered_link.get("url", "")) == wrapped and full._cursor_is_hand, "fullscreen tracks link hover")
	click.position = fpt
	check(full.handle(click) and opened.size() == 1, "fullscreen press waits for release")
	click.pressed = false
	check(full.handle(click) and opened.size() == 2 and opened[1] == wrapped, "fullscreen plain left-click opens link")
	full.close()
	check(full._hovered_link.is_empty() and not full._cursor_is_hand, "fullscreen close resets hover and cursor")
	holder.free()


func test_requested_pitch_survives_transient_geometry_and_follows_changed_target() -> void:
	var ctx := _setup_panel(Vector2(1920, 1080))
	var holder: Node3D = ctx.holder
	var view: View = ctx.view
	var panel: SeatedPanel = ctx.panel
	var wanted := panel.desired_grid(24)
	var area := panel.content_area()
	var target_cw := minf(area.x / (wanted.x + 2), area.y / (wanted.y * 2))

	# The host's first grid is the old, unresized PTY. Draw it at the requested pitch.
	_dense_grid(view, 200, 60, 1)
	panel.open_from_monitor(true)
	var framing_cw := panel.cell_width
	panel.set_requested_grid(wanted)
	check(not is_equal_approx(framing_cw, target_cw), "unresized grid would frame at another pitch: %.2f" % framing_cw)
	check(is_equal_approx(panel.cell_width, target_cw), "pending resize draws at the terminal_font_size pitch: %.2f vs %.2f"
		% [panel.cell_width, target_cw])
	check(panel.window.size.x == floori(area.x / target_cw) - 2 and panel.window.size.y == floori(area.y / (target_cw * 2)),
		"pending crop spans the requested grid: %s" % panel.window)
	var center := panel.target_rect().get_center()
	var inner := panel._inner_rect(panel.target_rect())
	check(panel.cell_at(center) == Fullscreen.crop_cell_at(view, panel._overlay, target_cw, inner, center),
		"hit testing uses the pending pitch")
	_dense_grid(view, wanted.x, wanted.y, 2)
	check(is_equal_approx(panel.cell_width, target_cw) and panel.window == Rect2i(Vector2i.ZERO, wanted),
		"adopted grid keeps the same pitch with no jump: %.2f" % panel.cell_width)
	_dense_grid(view, 80, 24, 3)
	check(is_equal_approx(panel.cell_width, target_cw), "an old grid after adoption keeps the requested pitch")
	panel.fit()
	check(panel.cell_width > target_cw, "explicit fit can enlarge the old grid")
	panel.fit()
	check(is_equal_approx(panel.cell_width, target_cw), "leaving explicit fit restores the requested pitch")

	var next := panel.desired_grid(16)
	var next_cw := minf(area.x / (next.x + 2), area.y / (next.y * 2))
	panel.set_requested_grid(next)
	check(is_equal_approx(panel.cell_width, next_cw), "new target changes pitch before its grid arrives")
	_dense_grid(view, next.x, next.y, 4)
	check(is_equal_approx(panel.cell_width, next_cw) and panel.window.size == next,
		"new target grid keeps the new pitch and shows all its rows and columns")

	var wheel := InputEventMouseButton.new()
	wheel.pressed = true
	wheel.ctrl_pressed = true
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	check(panel.handle(wheel) and not is_equal_approx(panel.cell_width, next_cw), "zoom overrides requested pitch")
	holder.free()


func test_ctrl_zero_fits_an_old_grid_cropped_at_requested_pitch() -> void:
	var ctx := _setup_panel()
	var holder: Node3D = ctx.holder
	var view: View = ctx.view
	var panel: SeatedPanel = ctx.panel
	_dense_grid(view, 80, 55)
	panel.open_from_monitor(true)
	panel.advance(0.2)
	var wanted := panel.desired_grid(16)
	panel.set_requested_grid(wanted)
	var requested_cw := panel.cell_width
	check(panel.window.size == Vector2i(80, 53) and wanted == Vector2i(195, 53),
		"requested pitch crops the old grid to 53 rows before fit")

	var fit_key := InputEventKey.new()
	fit_key.pressed = true
	fit_key.ctrl_pressed = true
	fit_key.keycode = KEY_0
	var area := panel.content_area()
	check(panel.handle(fit_key) and panel.window.size == view.grid_size
		and is_equal_approx(panel.cell_width, area.y / (view.grid_size.y * 2)),
		"Ctrl+0 should show all 55 rows, got %d at %.3f px" % [panel.window.size.y, panel.cell_width])
	check(panel.handle(fit_key) and panel.window.size.y == 53 and is_equal_approx(panel.cell_width, requested_cw),
		"second Ctrl+0 returns to the requested pitch")
	holder.free()


func test_entry_holds_mismatched_narrow_grid_until_resize_arrives_or_times_out() -> void:
	var ctx := _setup_panel(Vector2(1920, 1080))
	var holder: Node3D = ctx.holder
	var view: View = ctx.view
	var panel: SeatedPanel = ctx.panel
	var wanted := panel.desired_grid(16)

	# Sitting down when an old narrower PTY arrives before resize must hold painting it.
	panel.open_from_monitor(true)
	panel.set_requested_grid(wanted)
	_dense_grid(view, 80, 24, 1)
	check(panel.is_awaiting_resize(), "narrow pre-resize grid is held while resize is in flight")

	# Hover/link hit testing ignores held content while awaiting resize.
	var inner := panel._inner_rect(panel.target_rect())
	view._row_links[5] = [{"start": 0, "end": 20, "url": "https://held.example"}]
	panel.track_hover(inner.get_center())
	check(panel._hovered_link.is_empty(), "held pre-resize grid does not expose hidden links")

	# Once the requested grid arrives, the panel immediately reveals it.
	_dense_grid(view, wanted.x, wanted.y, 2)
	check(not panel.is_awaiting_resize(), "matching resized grid clears the entry hold immediately")

	# A late old grid arriving after adoption must NOT re-blank the live terminal.
	_dense_grid(view, 80, 24, 3)
	check(not panel.is_awaiting_resize(), "late transient grid after adoption stays visible")

	# A fixed-size pane never waits for resize.
	panel.close()
	view.clear()
	panel.open_from_monitor(true)
	panel.set_requested_grid(wanted)
	_dense_grid(view, 80, 24, 4, true)
	check(not panel.is_awaiting_resize(), "fixed-size grid reveals immediately")

	# An already-matching pane reveals immediately on sit.
	panel.close()
	view.clear()
	panel.open_from_monitor(true)
	panel.set_requested_grid(wanted)
	_dense_grid(view, wanted.x, wanted.y, 5)
	check(not panel.is_awaiting_resize(), "already-matching grid reveals immediately")

	# If a host clamps or ignores resize, the bounded timeout reveals the grid cleanly.
	panel.close()
	view.clear()
	panel.open_from_monitor(true)
	panel.set_requested_grid(wanted)
	_dense_grid(view, 80, 24, 6)
	check(panel.is_awaiting_resize(), "fresh entry holds mismatched grid again")
	panel.advance(1.0)
	check(panel.is_awaiting_resize(), "hold stays active before post-dispatch timeout")
	panel.advance(1.1)
	check(not panel.is_awaiting_resize(), "bounded timeout releases hold when host does not resize")

	# While waiting for companion grant/handshake over a relayed host, hold past RESIZE_HOLD_SECONDS,
	# then give a fresh post-dispatch window once grant arrives.
	panel.close()
	view.clear()
	panel.open_from_monitor(true)
	panel.set_resize_pending_grant(true)
	panel.set_requested_grid(wanted)
	_dense_grid(view, 200, 120, 7)
	panel.advance(2.5)
	check(panel.is_awaiting_resize(), "pending grant holds narrow grid past post-dispatch timeout")
	panel.set_resize_pending_grant(false)
	panel.advance(1.5)
	check(panel.is_awaiting_resize(), "clearing pending grant starts a fresh post-dispatch hold window")
	panel.advance(0.6)
	check(not panel.is_awaiting_resize(), "fresh post-dispatch window still times out if host ignores resize")

	# Even if grant never arrives, the handshake safety ceiling eventually releases the hold.
	panel.close()
	view.clear()
	panel.open_from_monitor(true)
	panel.set_resize_pending_grant(true)
	panel.set_requested_grid(wanted)
	_dense_grid(view, 200, 120, 8)
	panel.advance(5.1)
	check(not panel.is_awaiting_resize(), "handshake safety ceiling releases hold if grant never arrives")

	# Starting with an already-matching grid keeps grant pending; resizing before grant re-arms
	# the hold without extending the original handshake deadline.
	panel.close()
	view.clear()
	panel.open_from_monitor(true)
	panel.set_resize_pending_grant(true)
	panel.set_requested_grid(wanted)
	_dense_grid(view, wanted.x, wanted.y, 9)
	check(not panel.is_awaiting_resize(), "matching grid reveals immediately even while grant is pending")
	panel.advance(3.0)
	var resized_target := Vector2i(wanted.x - 40, wanted.y - 10)
	panel.set_requested_grid(resized_target)
	check(panel.is_awaiting_resize(), "changing target before grant re-arms hold on previously matching grid")
	panel.advance(1.8)
	check(panel.is_awaiting_resize(), "re-armed hold stays active until original handshake deadline")
	panel.advance(0.3)
	check(not panel.is_awaiting_resize(), "re-armed hold does not extend original handshake deadline")
	panel.set_requested_grid(Vector2i(wanted.x - 50, wanted.y - 12))
	check(not panel.is_awaiting_resize(), "expired handshake deadline does not re-arm on further resizes")

	# Read-only / helper panel with no requested grid never holds.
	panel.close()
	view.clear()
	panel.open_from_monitor(true)
	_dense_grid(view, 80, 24, 10)
	check(not panel.is_awaiting_resize(), "unrequested read-only grid reveals immediately")
	holder.free()


func _word_grid(view: View, size: Vector2i, seq: int, words: Array) -> void:
	var runs := []
	for y in size.y:
		runs.append([[0, words[y]]] if y < words.size() else [])
	view.receive({"type":"desk.terminal.grid", "seq":seq, "cols":size.x, "rows":size.y, "runs":runs,
		"cursor":{"visible":false}})


func test_cached_desk_grid_shows_at_once_and_the_live_attach_replaces_it() -> void:
	var ctx := _setup_panel(Vector2(1920, 1080))
	var holder: Node3D = ctx.holder
	var view: View = ctx.view
	var panel: SeatedPanel = ctx.panel
	var wanted := panel.desired_grid(16)
	_word_grid(view, wanted, 5, ["other"])
	panel.open_from_monitor(true)
	panel.set_resize_pending_grant(true)
	panel.set_requested_grid(wanted)

	# The companion repaints a parked desk as the next full grid, with no status between.
	_word_grid(view, wanted, 6, ["cached", "stale"])
	check(not panel.is_awaiting_resize() and panel.is_active(), "cached matching grid shows while grant is pending")
	check(view.row_data(0).tx_s == PackedStringArray(["cached"]), "cached grid replaces the previous desk")
	view.receive({"type":"desk.terminal.rows", "seq":8, "rows":[{"index":0, "runs":[[0, "early"]]}],
		"cursor":{"visible":false}})
	check(view.row_data(0).tx_s == PackedStringArray(["cached"]), "a patch past the next seq is ignored")

	# The live replay arrives as a fresh full grid and leaves nothing of the cached one.
	_word_grid(view, wanted, 7, ["fresh"])
	check(view.row_data(0).tx_s == PackedStringArray(["fresh"]) and view.row_data(1).tx_s.is_empty(),
		"live grid replaces every cached row")
	view.receive({"type":"desk.terminal.rows", "seq":8, "rows":[{"index":1, "runs":[[0, "typed"]]}],
		"cursor":{"visible":false}})
	check(view.row_data(1).tx_s == PackedStringArray(["typed"]), "live patches follow the fresh grid")
	panel.set_resize_pending_grant(false)
	check(not panel.is_awaiting_resize() and panel.is_active(), "grant keeps the live grid shown")

	# A cached grid of another size is held until the live attach brings the requested one.
	panel.close()
	view.clear()
	panel.open_from_monitor(true)
	panel.set_resize_pending_grant(true)
	panel.set_requested_grid(wanted)
	_word_grid(view, Vector2i(80, 24), 1, ["cached"])
	check(panel.is_awaiting_resize() and panel.is_active(), "mismatched cached grid is held, not revoked")
	_word_grid(view, wanted, 2, ["fresh"])
	check(not panel.is_awaiting_resize() and view.row_data(0).tx_s == PackedStringArray(["fresh"]),
		"live grid at the requested size ends the hold")

	# F11 fits a matching cached grid at the requested pitch at once.
	panel.close()
	view.clear()
	var screen := Fullscreen.new()
	holder.add_child(screen)
	screen.setup(view, 18)
	screen.set_anchors_preset(Control.PRESET_TOP_LEFT)
	screen.size = Vector2(1920, 1080)
	var full := screen.desired_grid(16)
	_word_grid(view, full, 1, ["cached"])
	screen.toggle()
	screen.set_requested_grid(full)
	var area := screen.content_area()
	check(is_equal_approx(screen.cell_width, minf(area.x / (full.x + 2), area.y / (full.y * 2))),
		"F11 draws a matching cached grid at the requested pitch")
	holder.free()


func test_fullscreen_keeps_requested_pitch_through_transient_grids() -> void:
	var ctx := _setup_panel(Vector2(1920, 1080))
	var holder: Node3D = ctx.holder
	var view: View = ctx.view
	var screen := Fullscreen.new()
	holder.add_child(screen)
	screen.setup(view, 18)
	screen.set_anchors_preset(Control.PRESET_TOP_LEFT)
	screen.size = Vector2(1920, 1080)
	_dense_grid(view, 200, 60, 1)
	screen.toggle()
	var wanted := screen.desired_grid(16)
	var area := screen.content_area()
	var target_cw := minf(area.x / (wanted.x + 2), area.y / (wanted.y * 2))
	screen.set_requested_grid(wanted)
	check(is_equal_approx(screen.cell_width, target_cw), "F11 pending resize draws at the requested pitch: %.2f vs %.2f"
		% [screen.cell_width, target_cw])
	_dense_grid(view, wanted.x, wanted.y, 2)
	check(is_equal_approx(screen.cell_width, target_cw), "F11 adopted grid keeps the pitch")
	_dense_grid(view, 80, 24, 3)
	check(is_equal_approx(screen.cell_width, target_cw), "F11 old grid after adoption keeps the pitch")
	screen.close()
	screen.toggle()
	check(not is_equal_approx(screen.cell_width, target_cw), "close clears the request for a later observer")
	holder.free()


func test_fold_draws_rows_patched_while_obscured_without_readback() -> void:
	var ctx := _setup_panel()
	var holder: Node3D = ctx.holder
	var view: View = ctx.view
	var surface: MeshInstance3D = ctx.surface
	var panel: SeatedPanel = ctx.panel
	var idle := surface.material_override
	_dense_grid(view)
	panel.open_from_monitor(true)
	panel.advance(0.2)
	view.set_monitor_obscured(true)
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var row := []
	for ch in "fresh".rpad(200):
		row.append({"text":ch, "width":1, "flags":0, "fg":null, "bg":null})
	var shown := panel.window.end.y - 1
	view.receive_image(7, Image.create_empty(2, 2, false, Image.FORMAT_RGBA8))
	var texture := view._image_textures[7]
	view.receive({"type":"desk.terminal.rows", "seq":2, "rows":[{"index":shown, "cells":row}],
		"images":[[7, 2, 0, panel.window.position.x, shown, 1, 1, 0, 0, 2, 2], [7, 2, 0, -5, -5, 1, 1, 0, 0, 2, 2]],
		"cursor":{"visible":true, "x":199, "y":117}})
	check(view.render_target_update_mode == SubViewport.UPDATE_DISABLED, "covered monitor skips the repaint")
	panel.fold_to_monitor(false)
	var fold := panel._fold
	check(panel.is_folding() and fold != null and fold.pen != null, "fold snapshots the visible rows")
	var last: View.CompiledRow = fold.rows[-1]
	check(fold.rows.size() == panel.window.size.y and last == view.row_data(shown)
		and view.row_data(shown).tx_s == PackedStringArray(["fresh"]), "fold draws the rows patched while obscured")
	check(fold.pen.fonts == view.native_fonts(), "fold draws with the screen fonts")
	view.set_monitor_obscured(false)
	check(view.render_target_update_mode == SubViewport.UPDATE_ONCE, "uncovered monitor catches up at once")
	view.clear()
	check(surface.material_override == idle and panel.has_snapshot(), "depart restores the idle monitor during the fold")
	check(fold.images.size() == 1 and is_same(fold.images[0].texture, texture), "fold retains visible pixels after clear")
	panel.advance(0.2)
	check(not panel.visible and not panel.has_snapshot(), "fold end releases the snapshot")

	# A new grid mid-fold leaves the snapshot alone.
	_dense_grid(view, 200, 120, 2)
	panel.open_from_monitor(true)
	panel.advance(0.2)
	panel.fold_to_monitor(false)
	var rows: Array = panel._fold.rows.duplicate()
	_dense_grid(view, 120, 40, 3)
	check(panel.is_folding() and panel._fold.rows == rows, "new focus content doesn't disturb the fold")
	panel.advance(0.2)
	check(not panel.visible and not panel.is_folding(), "the fold still finishes")

	# Blur mid-fold releases the snapshot too.
	panel.open_from_monitor(true)
	panel.advance(0.2)
	panel.fold_to_monitor(true)
	view.clear()
	panel.suspend(true)
	check(not panel.visible and not panel.has_snapshot(), "blur mid-fold releases the snapshot")
	holder.free()
