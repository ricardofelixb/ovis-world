extends "res://tests/case.gd"

const View = preload("res://core/terminal/terminal_view.gd")
const Fullscreen = preload("res://core/terminal/fullscreen.gd")


func _grid(view: View, seq := 1) -> void:
	# Output at the top, a detached prompt footer at the bottom.
	var cells := []
	var footer := ["| working", "────────", "> ", "────────", "~/project", "Pi"]
	for y in 120:
		var line := "output %d" % y if y in range(1, 11) else ""
		if y >= 114:
			line = footer[y - 114]
		for ch in line.rpad(200):
			cells.append({"text":ch, "width":1, "flags":0, "fg":null, "bg":null})
	view.receive({"type":"desk.terminal.grid", "seq":seq, "cols":200, "rows":120, "cells":cells,
		"cursor":{"visible":true, "x":2, "y":116}})


func test_screen_fonts_are_hinted_rasters_while_the_monitor_keeps_msdf() -> void:
	var view := View.new()
	_grid(view)
	var monitor := view._fonts[0].base_font as FontFile
	check(monitor.multichannel_signed_distance_field and monitor.generate_mipmaps, "desk monitor keeps MSDF mipmaps")
	var fonts := view.native_fonts()
	check(fonts.size() == 2, "regular and italic screen fonts")
	var native := fonts[0].base_font as FontFile
	check(native != monitor and fonts[1].base_font == native, "screen fonts share their own font file")
	check(not native.multichannel_signed_distance_field and not native.generate_mipmaps, "screen font is a plain raster")
	check(native.hinting == TextServer.HINTING_LIGHT, "screen font is hinted")
	check(native.subpixel_positioning == TextServer.SUBPIXEL_POSITIONING_AUTO, "screen font positions by subpixel")
	check(native.antialiasing == TextServer.FONT_ANTIALIASING_GRAY, "screen font uses grayscale coverage")
	check(is_equal_approx(fonts[1].variation_transform.y.x, -0.2), "screen italic keeps the slant")
	var pen := view.native_pen(10)
	check(pen.fonts == fonts and pen.cell == Vector2(10, 20) and pen.px == 17, "screen pen sizes the raster font")
	check(pen.exact_mono and absf(pen.mono_adv * pen.mono_scale - 10.0) < 0.05, "screen runs land on whole cells")
	check(view.native_pen(10) == pen and view.native_pen(11) != pen, "screen pen is cached per pitch")
	view.free()


func test_obscured_paint_skips_the_hidden_monitor_until_it_returns() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var view := View.new()
	tree.root.add_child(view)
	var surface := MeshInstance3D.new()
	surface.mesh = QuadMesh.new()
	view.mount(surface)
	_grid(view)
	var paints := PackedInt32Array([0])
	view.painted.connect(func() -> void: paints[0] += 1)
	view.set_monitor_obscured(true)
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var row := []
	for ch in "fresh".rpad(200):
		row.append({"text":ch, "width":1, "flags":0, "fg":null, "bg":null})
	view.receive({"type":"desk.terminal.rows", "seq":2, "rows":[{"index":3, "cells":row}],
		"cursor":{"visible":true, "x":2, "y":116}})
	check(paints[0] == 1, "obscured rows still notify the screen overlays")
	check(view.render_target_update_mode == SubViewport.UPDATE_DISABLED and view._texture_dirty,
		"obscured rows skip the hidden texture")
	view._paint()
	check(view.render_target_update_mode == SubViewport.UPDATE_DISABLED, "warm repaint stays off while obscured")
	view.set_monitor_obscured(false)
	check(view.render_target_update_mode == SubViewport.UPDATE_ONCE and not view._texture_dirty,
		"the monitor catches up as soon as it shows again")
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	view.set_monitor_obscured(true)
	view.set_monitor_obscured(false)
	check(view.render_target_update_mode == SubViewport.UPDATE_DISABLED, "a clean monitor isn't repainted")
	view.set_monitor_obscured(true)
	view._paint()
	view.clear()
	check(not view._texture_dirty, "clearing drops the pending repaint")
	surface.free()
	view.free()


func _check_geometry(screen: Fullscreen, view: View, label: String) -> void:
	var area := Rect2(Vector2.ZERO, screen.size - Vector2(0, screen._footer))
	var crop: View.Crop = screen._overlay
	var win := crop.window
	var cells := Fullscreen.crop_cells(view, crop, screen.cell_width, area)
	check(cells.position == cells.position.round() and cells.size.x == floorf(screen.cell_width + 0.001)
		and cells.size.y == cells.size.x * 2, "%s: cells snap to whole pixels %s" % [label, cells])
	var rows := Fullscreen.crop_rows(view, crop)
	check(rows.size() == win.size.y, "%s: one drawn row per window row" % label)
	var mismatches := 0
	for i in rows.size():
		for col: int in [win.position.x, win.end.x - 1]:
			var center := cells.position + Vector2((col - win.position.x + 0.5) * cells.size.x, (i + 0.5) * cells.size.y)
			if screen.cell_hit(center) != Vector2i(col, rows[i]) or screen.cell_at(center) != Vector2i(col, rows[i]):
				mismatches += 1
	check(mismatches == 0, "%s: hit testing lands on the drawn cells (%d off)" % [label, mismatches])
	var before := cells.position + Vector2(-0.5, 0.5 * cells.size.y)
	check(screen.cell_hit(before).x == -1, "%s: the edge before the first drawn column misses" % label)
	var last := rows.size() - 1
	var link := {"spans":[{"row":rows[last], "start":win.position.x, "end":win.end.x}]}
	var lines := Fullscreen.link_underlines(view, crop, screen.cell_width, area, link)
	var top := cells.position.y + last * cells.size.y
	var rect: Rect2 = lines[0][0] if lines.size() == 1 else Rect2()
	check(rect.position.x == cells.position.x and rect.end.x == cells.position.x + win.size.x * cells.size.x
		and rect.position.y > top and rect.end.y < top + cells.size.y,
		"%s: link underline sits inside the drawn row %s" % [label, rect])


func test_direct_cells_match_hit_testing_and_link_underlines() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var view := View.new()
	tree.root.add_child(view)
	var screen := Fullscreen.new()
	tree.root.add_child(screen)
	screen.setup(view, 18)
	screen.set_anchors_preset(Control.PRESET_TOP_LEFT)
	screen.size = Vector2(1913, 1077)
	_grid(view)
	screen.toggle()
	check(screen.footer_rows == 6, "the prompt is detached")
	_check_geometry(screen, view, "footer")
	screen.zoom(2)
	_check_geometry(screen, view, "zoom")
	screen.fit()
	_check_geometry(screen, view, "fit")
	screen.free()
	view.free()
