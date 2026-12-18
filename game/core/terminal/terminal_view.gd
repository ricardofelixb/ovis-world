extends SubViewport

signal painted

const FONT_PATH := "res://core/terminal/JetBrainsMono-Regular.ttf"
const PAPER := Color("101820")
const INK := Color("e1e9ed")

var grid_size := Vector2i.ZERO
var cell_size := Vector2i.ZERO
var cursor: Dictionary = {}
var monitor := Crop.new()
# Each 32 × 9 block of 1:2 cells has the panel's exact aspect ratio.
const BLOCK := Vector2i(32, 9)
var _zoom := 0
var _seq := 0
var _generation := 0
var _surface: MeshInstance3D
var _idle: Material
var _glass := StandardMaterial3D.new()
var _fonts: Array[FontVariation] = []
var _lines: Array[Line] = []
var _background := ColorRect.new()
var _notice := Label.new()


func _init() -> void:
	# Off-tree desk sessions can be freed without ever reaching _ready.
	add_child(_background)
	add_child(_notice)


func _ready() -> void:
	disable_3d = true
	gui_disable_input = true
	render_target_update_mode = UPDATE_DISABLED
	_glass.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_glass.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_glass.albedo_texture = get_texture()
	_background.color = PAPER
	_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_notice.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_notice.add_theme_font_size_override("font_size", 80)


func _load_fonts() -> void:
	if not _fonts.is_empty():
		return
	var base := FontFile.new()
	if not OS.has_feature("editor"):
		base = load(FONT_PATH) as FontFile
	else:
		# The headless test runner also works before the first editor import.
		base.load_dynamic_font(FONT_PATH)
	base.multichannel_signed_distance_field = true
	base.generate_mipmaps = true
	for italic in 2:
		var font := FontVariation.new()
		font.base_font = base
		if italic:
			font.variation_transform = Transform2D(Vector2.RIGHT, Vector2(-0.2, 1), Vector2.ZERO)
		_fonts.append(font)
	_notice.add_theme_font_override("font", _fonts[0])


func mount(surface: MeshInstance3D) -> void:
	if _surface == surface:
		return
	if is_instance_valid(_surface):
		_surface.material_override = _idle
	_surface = surface
	_idle = surface.material_override
	if not _lines.is_empty() or not _notice.text.is_empty():
		surface.material_override = _glass


func hits_monitor(point: Vector2) -> bool:
	if not is_instance_valid(_surface) or not _surface.is_visible_in_tree():
		return false
	var eye := _surface.get_viewport().get_camera_3d()
	if not eye:
		return false
	var origin := _surface.to_local(eye.project_ray_origin(point))
	var ray := _surface.global_basis.inverse() * eye.project_ray_normal(point)
	return _surface.get_aabb().grow(0.001).intersects_ray(origin, ray) is Vector3


func clear() -> void:
	_generation += 1
	if is_instance_valid(_surface):
		_surface.material_override = _idle
	for line in _lines:
		line.free()
	_lines.clear()
	_notice.text = ""
	grid_size = Vector2i.ZERO
	cursor = {}
	monitor = Crop.new()
	_zoom = 0
	_glass.uv1_offset = Vector3.ZERO
	_glass.uv1_scale = Vector3.ONE
	_seq = 0
	size = Vector2i(2, 2)
	render_target_update_mode = UPDATE_DISABLED


func receive(frame: Dictionary) -> void:
	if frame.type == "desk.terminal.status":
		clear()
		if str(frame.message).is_empty():
			return
		_load_fonts()
		size = Vector2i(3840, 2160)
		_notice.size = size
		_notice.text = frame.message
	elif frame.type == "desk.terminal.grid" and frame.seq > _seq:
		clear()
		_load_fonts()
		_seq = frame.seq
		var cols: int = frame.cols
		var rows: int = frame.rows
		grid_size = Vector2i(cols, rows)
		var unit := maxi(240, maxi(ceili(cols * 11.0 / 16), ceili(rows * 22.0 / 9)))
		size = Vector2i(16, 9) * unit
		var width := floori(minf(size.x / float(cols), size.y / (2.0 * rows)))
		cell_size = Vector2i(width, width * 2)
		var origin := ((size - cell_size * grid_size) * 0.5).floor()
		var cells: Array = frame.cells
		for y in rows:
			var line := Line.new()
			line.position = origin + Vector2(0, y * cell_size.y)
			line.cell = cell_size
			line.fonts = _fonts
			line.cells = cells.slice(y * cols, (y + 1) * cols)
			_lines.append(line)
			add_child(line)
	elif frame.type == "desk.terminal.rows" and not _lines.is_empty() and frame.seq == _seq + 1:
		_seq = frame.seq
		for row: Dictionary in frame.rows:
			var index: int = row.index
			var line := _lines[index]
			line.cells = row.cells
			line.queue_redraw()
	else:
		return
	if cursor.get("visible", false):
		_set_cursor({})
	cursor = frame.get("cursor", {})
	if cursor.get("visible", false):
		_set_cursor(cursor)
	frame_monitor()
	_background.size = size
	if is_instance_valid(_surface):
		_surface.material_override = _glass
	_paint()
	if frame.type == "desk.terminal.grid" and is_inside_tree():
		_warm_paint(_generation, _seq)


func prompt() -> Vector2i:
	if cursor.get("visible", false):
		var point := Vector2i.ZERO
		point.x = cursor.x
		point.y = cursor.y
		return point
	# Some TUIs draw their own caret. Ignore stale coordinates and trailing blanks.
	for y in range(_lines.size() - 1, -1, -1):
		if _lines[y].has_text:
			return Vector2i(0, y)
	return Vector2i(0, grid_size.y - 1)


func source(window: Rect2i) -> Rect2:
	var origin := ((size - cell_size * grid_size) * 0.5).floor()
	return Rect2(origin + Vector2(window.position * cell_size), Vector2(window.size * cell_size))


func frame_monitor(zoom := 0) -> void:
	if grid_size == Vector2i.ZERO:
		return
	var blocks := Vector2(grid_size) / Vector2(BLOCK)
	var fit := maxf(blocks.x, blocks.y)
	var base := minf(4, minf(blocks.x, blocks.y))
	# Keep near-16:9 terminals intact. Otherwise fill the short axis and
	# round the cropped one up so any padding falls outside the grid.
	if fit <= 4 and base >= fit * 0.9:
		base = fit
	var zoom_out := 0 if base == fit else ceili(fit) - floori(base)
	_zoom = clampi(_zoom + zoom, -zoom_out, ceili(base) - 1)
	var level := base
	if _zoom != 0:
		level = (ceilf(base) if _zoom > 0 else floorf(base)) - _zoom
	var span := Vector2i((Vector2(BLOCK) * level).ceil()).min(grid_size)
	monitor.layout(grid_size, span, prompt())
	if span == grid_size:
		_glass.uv1_offset = Vector3.ZERO
		_glass.uv1_scale = Vector3.ONE
		return
	var region := source(monitor.window)
	var extent := Vector2(BLOCK * cell_size) * maxf(span.x / float(BLOCK.x), span.y / float(BLOCK.y))
	var offset := (region.get_center() - extent * 0.5) / Vector2(size)
	var scale := extent / Vector2(size)
	_glass.uv1_offset = Vector3(offset.x, offset.y, 0)
	_glass.uv1_scale = Vector3(scale.x, scale.y, 1)


# Both displays inspect the same retained rows, but keep independent framing.
class Crop:
	var window := Rect2i()
	var following := true

	func layout(grid: Vector2i, span: Vector2i, point: Vector2i) -> void:
		window.size = span
		if following:
			# Move in chunks, leaving room to type without shifting every keystroke.
			var margin := mini(4, span.x / 4)
			var room := span.x / 4
			if point.x < window.position.x + margin:
				window.position.x = point.x - room
			elif point.x >= window.end.x - margin:
				window.position.x = point.x + room + 1 - span.x
			window.position.y = point.y - floori(span.y * 0.75)
		window.position = window.position.maxi(0).min(grid - span)


func _paint() -> void:
	render_target_update_mode = UPDATE_ONCE
	painted.emit()


# A cold release can show only a band of rows until the next render. Replay
# retained draw lists once after startup, unless new data already did so.
func _warm_paint(generation: int, seq: int) -> void:
	await RenderingServer.frame_post_draw
	if not is_inside_tree() or generation != _generation:
		return
	await get_tree().create_timer(0.35).timeout
	if generation == _generation and seq == _seq:
		_paint()


func _set_cursor(value: Dictionary) -> void:
	var index: int = cursor.y
	var line := _lines[index]
	line.caret = value
	line.queue_redraw()


# Retain draw lists per row; cursor motion only invalidates the two affected rows.
class Line extends Node2D:
	var cell: Vector2
	var fonts: Array[FontVariation]
	var has_text := false
	var cells: Array:
		set(value):
			cells = value
			has_text = false
			for c: Dictionary in cells:
				var flags: int = c.get("flags", 0)
				if c.text != "" and c.text != " " and not flags & 32:
					has_text = true
					break
	var caret: Dictionary

	func colour(value: Variant, fallback: Color) -> Color:
		if value == null:
			return fallback
		var rgb: int = value
		return Color.hex((rgb << 8) | 255)

	func _draw() -> void:
		var px := roundi(cell.x / 0.6)
		var baseline := roundf(cell.y * 0.81)
		var cx: int = caret.get("x", -1)
		if caret.get("wideTail", false):
			cx -= 1
		for x in cells.size():
			var c: Dictionary = cells[x]
			if c.width == 0:
				continue
			var width: int = c.width
			var rect := Rect2(x * cell.x, 0, cell.x * width, cell.y)
			var flags: int = c.flags
			var fg := colour(c.fg, INK)
			var bg := colour(c.bg, PAPER)
			var shape: String = caret.get("style", "block") if x == cx else ""
			if bool(flags & 16) != (shape == "block"):
				var swap := fg
				fg = bg
				bg = swap
			if bg != PAPER:
				draw_rect(rect, bg)
			if flags & 4:
				fg = fg.lerp(bg, 0.5)
			if not flags & 32 and c.text != "" and c.text != " ":
				var font := fonts[(flags >> 1) & 1]
				var pos := Vector2(rect.position.x, baseline)
				draw_string(font, pos, str(c.text), HORIZONTAL_ALIGNMENT_LEFT, -1, px, fg)
				# Emboldening the MSDF outline folds narrow counters on m and w.
				if flags & 1:
					draw_string(font, pos + Vector2.RIGHT, str(c.text), HORIZONTAL_ALIGNMENT_LEFT, -1, px, fg)
			if flags & 0x700 or shape == "underline":
				draw_rect(Rect2(rect.position.x, cell.y - 4, rect.size.x, 3), fg)
			if shape == "bar":
				draw_rect(Rect2(rect.position, Vector2(3, cell.y)), fg)
			elif shape == "hollow":
				draw_rect(rect, fg, false, 2)
