extends SubViewport

signal painted

const FONT_PATH := "res://core/terminal/JetBrainsMono-Regular.ttf"
const PAPER := Color("101820")
const INK := Color("e1e9ed")

var grid_size := Vector2i.ZERO
var cell_size := Vector2i.ZERO
var cursor: Dictionary = {}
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
	_background.size = size
	if is_instance_valid(_surface):
		_surface.material_override = _glass
	_paint()
	if frame.type == "desk.terminal.grid" and is_inside_tree():
		_warm_paint(_generation, _seq)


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
	var cells: Array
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
