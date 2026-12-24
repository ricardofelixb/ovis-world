extends SubViewport

signal painted

const FONT_PATH := "res://core/terminal/JetBrainsMono-Regular.ttf"
const PAPER := Color("101820")
const INK := Color("e1e9ed")
const MAX_FOOTER_ROWS := 8
const MIN_GAP_ROWS := 8
const SIDE_PADDING := 1.03
const MAX_URL_LENGTH := 2048
static var _file_path := RegEx.create_from_string("^(?:/(?!/)|~/|[A-Za-z]:[\\\\/])[^\\x{00}-\\x{1f}\\x{7f}-\\x{9f}]+\\z")
# Against the pane's folder. The host refuses any `..` segment.
static var _relative_path := RegEx.create_from_string("^(?![~/])(?!(?:.*/)?\\.\\.(?:/|\\z))[^:\\\\\\x{00}-\\x{1f}\\x{7f}-\\x{9f}]+\\z")

var paper: Color:
	get: return _background.color
var grid_size := Vector2i.ZERO
var grid_fixed := false
# Cap magnification on small PTYs and leave side bearings on wide ones.
# Only the native grid sets the pitch, never the length of a painted line.
var framing_cols: float:
	get: return maxi(grid_size.x, 140) * SIDE_PADDING
var cell_size := Vector2i.ZERO
var cursor: Dictionary = {}
var monitor := Crop.new()
var mouse_tracking := false
var alternate_screen := false
# Each 32 × 9 block of 1:2 cells has the panel's exact aspect ratio.
const BLOCK := Vector2i(32, 9)
const ZOOM_STEP := 1.2
# 120 rows keep 22 px rows; denser grids get a finer pitch, not a bigger texture.
const MAX_UNIT := 320
var _width_rows := 0
var _texture_rows := 0
var _zoom := 0
var _seq := 0
var _generation := 0
var _surface: MeshInstance3D
var _idle: Material
var _obscured := false
var _blank := StandardMaterial3D.new()
var _glass := StandardMaterial3D.new()
var _split := ShaderMaterial.new()
var _fonts: Array[FontVariation] = []
var _glyph_task := -1
var _stop_glyphs: Semaphore
# Hinted raster fonts for the 2D displays, which draw at 1:1 screen pixels.
var _native_fonts: Array[FontVariation] = []
var _pen: Pen
var _native_pen: Pen
var _marker := Color.TRANSPARENT
var _lines: Array[Line] = []
var _row_links: Array[Array] = []
var _image_textures: Dictionary[int, ImageTexture] = {}
var _placements: Array[Dictionary] = []
var _image_layers: Dictionary[int, Node2D] = {}
var _background := ColorRect.new()
var _notice := Label.new()
# The 2D displays draw rows themselves while they cover the monitor, so its
# texture is repainted only once it shows again.
var _texture_dirty := false
# Mirrors the high contrast filter on the texture for the 2D displays.
var high_contrast := false:
	set(value):
		if high_contrast != value:
			high_contrast = value
			_paint()


func _init() -> void:
	# Off-tree desk sessions can be freed without ever reaching _ready.
	_blank.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_blank.albedo_color = PAPER
	_background.z_index = -2
	add_child(_background)
	add_child(_notice)


func _ready() -> void:
	disable_3d = true
	gui_disable_input = true
	msaa_2d = Viewport.MSAA_DISABLED
	use_hdr_2d = false
	render_target_clear_mode = CLEAR_MODE_NEVER
	render_target_update_mode = UPDATE_DISABLED
	_glass.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_glass.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_glass.albedo_texture = get_texture()
	_split.shader = Shader.new()
	# Take derivatives before skipping blank rows, so filtering at the seam
	# uses the same pixel footprint as the rest of the monitor.
	_split.shader.code = """
		shader_type spatial;
		render_mode unshaded;
		uniform sampler2D grid : source_color, filter_linear_mipmap_anisotropic;
		uniform vec2 offset;
		uniform vec2 scale;
		uniform float seam;
		uniform float skip_rows;
		void fragment() {
			vec2 uv = offset + UV * scale;
			vec2 sample_uv = uv + vec2(0.0, step(seam, UV.y) * skip_rows);
			ALBEDO = textureGrad(grid, sample_uv, dFdx(uv), dFdy(uv)).rgb;
		}
	"""
	_split.set_shader_parameter(&"grid", get_texture())
	_background.color = PAPER
	_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_notice.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_notice.add_theme_font_size_override("font_size", 40)
	_load_fonts()
	var font := _fonts[0]
	var size := Vector2i((font.base_font as FontFile).msdf_size, 0)
	_stop_glyphs = Semaphore.new()
	_glyph_task = WorkerThreadPool.add_task(_warm_ascii.bind(
		TextServerManager.get_primary_interface(), font.get_rids()[0], size, _stop_glyphs))


static func _warm_ascii(server: TextServer, font: RID, size: Vector2i, stop: Semaphore) -> void:
	# TextServer locks the font for the whole range. Release it between glyphs for live draws.
	for code in range(32, 127):
		if stop.try_wait():
			return
		server.font_render_range(font, size, code, code)


func _exit_tree() -> void:
	if _glyph_task != -1:
		_stop_glyphs.post()
		WorkerThreadPool.wait_for_task_completion(_glyph_task)
		_glyph_task = -1


func _load_fonts() -> void:
	if not _fonts.is_empty():
		return
	var base := _font_file(ResourceLoader.CACHE_MODE_REUSE)
	base.multichannel_signed_distance_field = true
	base.generate_mipmaps = true
	_fonts = _font_pair(base)
	# The monitor samples its texture in 3D. Screens show glyphs 1:1, where a
	# hinted raster is sharper than a distance field.
	var native := _font_file(ResourceLoader.CACHE_MODE_IGNORE)
	native.multichannel_signed_distance_field = false
	native.generate_mipmaps = false
	native.hinting = TextServer.HINTING_LIGHT
	native.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_AUTO
	native.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	# Keep whole-pixel advances so runs stay on the cell grid.
	native.keep_rounding_remainders = false
	_native_fonts = _font_pair(native)
	_notice.add_theme_font_override("font", _fonts[0])


static func _font_file(cache: ResourceLoader.CacheMode) -> FontFile:
	if OS.has_feature("editor"):
		# The headless test runner also works before the first editor import.
		var file := FontFile.new()
		file.load_dynamic_font(FONT_PATH)
		return file
	return ResourceLoader.load(FONT_PATH, "FontFile", cache) as FontFile


static func _font_pair(base: FontFile) -> Array[FontVariation]:
	var fonts: Array[FontVariation] = []
	for italic in 2:
		var font := FontVariation.new()
		font.base_font = base
		if italic:
			font.variation_transform = Transform2D(Vector2.RIGHT, Vector2(-0.2, 1), Vector2.ZERO)
		fonts.append(font)
	return fonts


func native_fonts() -> Array[FontVariation]:
	_load_fonts()
	return _native_fonts


# The screen pen for a whole-pixel cell pitch, in the current grid's colors.
func native_pen(pitch: int) -> Pen:
	var pen := _native_pen
	if not pen or pen.cell.x != pitch or pen.marker != _marker or pen.paper != paper or pen.contrast != high_contrast:
		pen = Pen.new(Vector2(pitch, pitch * 2), native_fonts(), _marker, paper, true)
		pen.contrast = high_contrast
		_native_pen = pen
	return pen


func row_count() -> int:
	return _lines.size()


func row_data(y: int) -> CompiledRow:
	return _lines[y].data if y >= 0 and y < _lines.size() else null


func row_caret(y: int) -> Dictionary:
	return _lines[y].caret if y >= 0 and y < _lines.size() else {}


func marker() -> Color:
	return _marker


func notice_text() -> String:
	return _notice.text if grid_size == Vector2i.ZERO else ""


func mount(surface: MeshInstance3D) -> void:
	if _surface == surface:
		return
	if is_instance_valid(_surface):
		_surface.material_override = _idle
	_surface = surface
	_idle = surface.material_override
	if _has_content():
		surface.material_override = _active_material()


func _has_content() -> bool:
	return not _lines.is_empty() or not _notice.text.is_empty()


func _active_material() -> Material:
	if _obscured:
		_blank.albedo_color = paper
		return _blank
	if not _lines.is_empty() and monitor.footer_rows:
		return _split
	return _glass


func set_monitor_obscured(obscured: bool) -> void:
	if _obscured == obscured:
		return
	_obscured = obscured
	if is_instance_valid(_surface) and _has_content():
		_surface.material_override = _active_material()
	if not obscured and _texture_dirty:
		_texture_dirty = false
		if _has_content():
			render_target_update_mode = UPDATE_ONCE


func hits_monitor(point: Vector2) -> bool:
	if not is_instance_valid(_surface) or not _surface.is_visible_in_tree():
		return false
	var eye := _surface.get_viewport().get_camera_3d()
	if not eye:
		return false
	var origin := _surface.to_local(eye.project_ray_origin(point))
	var ray := _surface.global_basis.inverse() * eye.project_ray_normal(point)
	return _surface.get_aabb().grow(0.001).intersects_ray(origin, ray) is Vector3


func monitor_rect() -> Rect2:
	if not is_instance_valid(_surface) or not _surface.is_visible_in_tree():
		return Rect2()
	var viewport := _surface.get_viewport()
	if not viewport:
		return Rect2()
	var eye := viewport.get_camera_3d()
	if not eye:
		return Rect2()
	var aabb := _surface.get_aabb()
	if aabb.size.is_zero_approx():
		return Rect2()
	var xform := _surface.global_transform
	var min_pt := Vector2(INF, INF)
	var max_pt := Vector2(-INF, -INF)
	for i in 8:
		var world := xform * aabb.get_endpoint(i)
		if eye.is_position_behind(world):
			return Rect2()
		var pt := eye.unproject_position(world)
		min_pt = min_pt.min(pt)
		max_pt = max_pt.max(pt)
	var rect := Rect2(min_pt, max_pt - min_pt)
	if rect.size.x < 1.0 or rect.size.y < 1.0:
		return Rect2()
	var view_rect := viewport.get_visible_rect()
	if view_rect.has_area() and not view_rect.intersects(rect):
		return Rect2()
	return rect


func clear() -> void:
	_clear_grid()


func _clear_grid(keep_framing := false, keep_obscured := false, keep_lines := false) -> void:
	_generation += 1
	if not keep_obscured:
		_obscured = false
	if is_instance_valid(_surface):
		_surface.material_override = _idle
	if not keep_lines:
		_placements.clear()
		_image_textures.clear()
		for layer: Node2D in _image_layers.values():
			layer.free()
		_image_layers.clear()
		for line in _lines:
			line.free()
		_lines.clear()
	_row_links.clear()
	_notice.text = ""
	_background.color = PAPER
	grid_size = Vector2i.ZERO
	grid_fixed = false
	cursor = {}
	mouse_tracking = false
	alternate_screen = false
	if not keep_framing:
		monitor = Crop.new()
		_zoom = 0
	_glass.uv1_offset = Vector3.ZERO
	_glass.uv1_scale = Vector3.ONE
	_seq = 0
	_marker = Color.TRANSPARENT
	size = Vector2i(2, 2)
	_texture_dirty = false
	render_target_update_mode = UPDATE_DISABLED


# Like Ovis cellPaint, adjust only the drawn ink, never the stored cell or its
# background. Each worker owns one cache for all rows of its frame.
class Contrast:
	const MIN_RATIO := 4.5
	var _colors: Dictionary[Vector3i, Color] = {}

	static func _drawing(text: String) -> bool:
		var code := text.unicode_at(0)
		return (code >= 0x2500 and code <= 0x259f and (code < 0x2571 or code > 0x2573)) \
			or (code >= 0xe0a4 and code <= 0xe0d6)

	# Round each sRGB channel to the nearest byte before testing contrast.
	static func _mix(a: Color, b: Color, step: int) -> Color:
		var keep := 10 - step
		return Color.from_rgba8((a.r8 * keep + b.r8 * step + 5) / 10,
			(a.g8 * keep + b.g8 * step + 5) / 10, (a.b8 * keep + b.b8 * step + 5) / 10)

	static func _passes(fg: Color, under: float) -> bool:
		var ink := fg.srgb_to_linear().get_luminance()
		return maxf(ink, under) + 0.05 >= MIN_RATIO * (minf(ink, under) + 0.05)

	static func _readable(fg: Color, under: float) -> Color:
		if _passes(fg, under):
			return fg
		# If even white fails on a midtone, skip the futile steps toward it.
		var target := Color.WHITE if under < 0.5 and _passes(Color.WHITE, under) else Color.BLACK
		for step in range(1, 10):
			var candidate := _mix(fg, target, step)
			if _passes(candidate, under):
				return candidate
		return target

	func paint(fg: Color, bg: Color, text: String, dim: bool, explicit: bool) -> Color:
		if _drawing(text):
			return fg.lerp(bg, 0.5) if dim else fg
		var key := Vector3i(fg.to_rgba32() >> 8, bg.to_rgba32() >> 8, int(dim) | (int(explicit) << 1))
		if _colors.has(key):
			return _colors[key]
		var under := bg.srgb_to_linear().get_luminance()
		var result := _readable(fg, under) if explicit else fg
		if dim:
			result = _readable(_mix(result, bg, 5), under)
		_colors[key] = result
		return result


# Pure helper safe to call on WorkerThreadPool. Compiles a row of cell dicts
# into run-length merged draw arrays so the main thread never iterates or frees
# thousands of per-cell Dictionaries.
static func compile_row(cells: Array, ink := INK, background := PAPER, contrast: Contrast = null) -> CompiledRow:
	var out := CompiledRow.new()
	var n := cells.size()
	var bg_x := PackedInt32Array()
	var bg_w := PackedInt32Array()
	var bg_c := PackedColorArray()
	var tx_x := PackedInt32Array()
	var tx_s := PackedStringArray()
	var tx_c := PackedColorArray()
	var tx_f := PackedInt32Array()
	var tx_ascii := PackedByteArray()
	var ul_x := PackedInt32Array()
	var ul_w := PackedInt32Array()
	var ul_c := PackedColorArray()
	var cell_text := PackedStringArray()
	var cell_fg := PackedColorArray()
	var cell_bg := PackedColorArray()
	var cell_flags := PackedInt32Array()
	var cell_width := PackedByteArray()
	cell_text.resize(n)
	cell_fg.resize(n)
	cell_bg.resize(n)
	cell_flags.resize(n)
	cell_width.resize(n)

	var cur_bg_x := -1
	var cur_bg_end := -1
	var cur_bg_c := background
	var cur_ul_x := -1
	var cur_ul_end := -1
	var cur_ul_c := ink
	var cur_tx_x := -1
	var cur_tx_end := -1
	var cur_tx_s := ""
	var cur_tx_c := ink
	var cur_tx_f := -1

	for x in n:
		var c: Dictionary = cells[x]
		var width: int = c.width
		cell_width[x] = width
		if width == 0:
			continue
		var flags: int = c.get("flags", 0)
		var raw_text: String = str(c.text)
		var fg_val: Variant = c.fg
		var bg_val: Variant = c.bg
		# Fast path for completely default blank cells (most of a terminal line).
		if flags == 0 and fg_val == null and bg_val == null and (raw_text.is_empty() or raw_text == " "):
			cell_fg[x] = ink
			cell_bg[x] = background
			continue
		var fg := _hex_color(fg_val, ink)
		var bg := _hex_color(bg_val, background)
		if flags & 16:
			var swap := fg
			fg = bg
			bg = swap
		var explicit := fg_val != null or bg_val != null or (flags & 16) != 0
		var visible_ink := not (flags & 32) and not raw_text.is_empty() and (raw_text != " " or flags & 0x700)
		if contrast and visible_ink and (explicit or flags & 4):
			fg = contrast.paint(fg, bg, raw_text, (flags & 4) != 0, explicit)
		elif flags & 4:
			fg = fg.lerp(bg, 0.5)
		cell_text[x] = raw_text
		cell_fg[x] = fg
		cell_bg[x] = bg
		cell_flags[x] = flags

		if bg != background:
			if cur_bg_x >= 0 and x == cur_bg_end and bg == cur_bg_c:
				cur_bg_end = x + width
			else:
				if cur_bg_x >= 0:
					bg_x.append(cur_bg_x)
					bg_w.append(cur_bg_end - cur_bg_x)
					bg_c.append(cur_bg_c)
				cur_bg_x = x
				cur_bg_end = x + width
				cur_bg_c = bg
		if flags & 0x700:
			if cur_ul_x >= 0 and x == cur_ul_end and fg == cur_ul_c:
				cur_ul_end = x + width
			else:
				if cur_ul_x >= 0:
					ul_x.append(cur_ul_x)
					ul_w.append(cur_ul_end - cur_ul_x)
					ul_c.append(cur_ul_c)
				cur_ul_x = x
				cur_ul_end = x + width
				cur_ul_c = fg
		if not (flags & 32) and not raw_text.is_empty() and raw_text != " ":
			var style_flags := flags & 3
			var is_ascii := width == 1 and raw_text.length() == 1 and raw_text.unicode_at(0) >= 33 and raw_text.unicode_at(0) <= 126
			if is_ascii and cur_tx_x >= 0 and x == cur_tx_end and fg == cur_tx_c and style_flags == cur_tx_f:
				cur_tx_s += raw_text
				cur_tx_end = x + 1
			else:
				if cur_tx_x >= 0:
					tx_x.append(cur_tx_x)
					tx_s.append(cur_tx_s)
					tx_c.append(cur_tx_c)
					tx_f.append(cur_tx_f)
					tx_ascii.append(1)
					cur_tx_x = -1
				if is_ascii:
					cur_tx_x = x
					cur_tx_end = x + 1
					cur_tx_s = raw_text
					cur_tx_c = fg
					cur_tx_f = style_flags
				else:
					tx_x.append(x)
					tx_s.append(raw_text)
					tx_c.append(fg)
					tx_f.append(style_flags)
					tx_ascii.append(0)

	if cur_bg_x >= 0:
		bg_x.append(cur_bg_x)
		bg_w.append(cur_bg_end - cur_bg_x)
		bg_c.append(cur_bg_c)
	if cur_ul_x >= 0:
		ul_x.append(cur_ul_x)
		ul_w.append(cur_ul_end - cur_ul_x)
		ul_c.append(cur_ul_c)
	if cur_tx_x >= 0:
		tx_x.append(cur_tx_x)
		tx_s.append(cur_tx_s)
		tx_c.append(cur_tx_c)
		tx_f.append(cur_tx_f)
		tx_ascii.append(1)

	out.bg_x = bg_x
	out.bg_w = bg_w
	out.bg_c = bg_c
	out.tx_x = tx_x
	out.tx_s = tx_s
	out.tx_c = tx_c
	out.tx_f = tx_f
	out.tx_ascii = tx_ascii
	out.ul_x = ul_x
	out.ul_w = ul_w
	out.ul_c = ul_c
	out.cell_text = cell_text
	out.cell_fg = cell_fg
	out.cell_bg = cell_bg
	out.cell_flags = cell_flags
	out.cell_width = cell_width
	out.has_text = not tx_x.is_empty()
	return out


static func _push_bg(out: CompiledRow, x: int, w: int, c: Color) -> void:
	var last := out.bg_x.size() - 1
	if last >= 0 and out.bg_x[last] + out.bg_w[last] == x and out.bg_c[last] == c:
		out.bg_w[last] += w
	else:
		out.bg_x.append(x)
		out.bg_w.append(w)
		out.bg_c.append(c)


static func _push_ul(out: CompiledRow, x: int, w: int, c: Color) -> void:
	var last := out.ul_x.size() - 1
	if last >= 0 and out.ul_x[last] + out.ul_w[last] == x and out.ul_c[last] == c:
		out.ul_w[last] += w
	else:
		out.ul_x.append(x)
		out.ul_w.append(w)
		out.ul_c.append(c)


static func _push_ascii(out: CompiledRow, x: int, s: String, c: Color, f: int) -> void:
	var last := out.tx_x.size() - 1
	if last >= 0 and out.tx_ascii[last] == 1 and out.tx_x[last] + out.tx_s[last].length() == x and out.tx_c[last] == c and out.tx_f[last] == f:
		out.tx_s[last] += s
	else:
		out.tx_x.append(x)
		out.tx_s.append(s)
		out.tx_c.append(c)
		out.tx_f.append(f)
		out.tx_ascii.append(1)


static func compile_row_runs(runs: Array, cols: int, ink := INK, background := PAPER, contrast: Contrast = null) -> CompiledRow:
	var out := CompiledRow.new()
	var cell_text := PackedStringArray()
	var cell_fg := PackedColorArray()
	var cell_bg := PackedColorArray()
	var cell_flags := PackedInt32Array()
	var cell_width := PackedByteArray()
	cell_text.resize(cols)
	cell_fg.resize(cols)
	cell_fg.fill(ink)
	cell_bg.resize(cols)
	cell_bg.fill(background)
	cell_flags.resize(cols)
	cell_width.resize(cols)
	cell_width.fill(1)

	for raw_run: Variant in runs:
		var run: Array = raw_run
		var r_len := run.size()
		if r_len < 2:
			continue
		var start_x: int = run[0]
		if start_x < 0 or start_x >= cols:
			continue
		var text: String = str(run[1])
		var fg_val: Variant = run[2] if r_len > 2 else null
		var bg_val: Variant = run[3] if r_len > 3 else null
		var flags: int = run[4] if r_len > 4 else 0
		var single_w: int = run[5] if r_len > 5 else 0
		var plain := flags == 0 and fg_val == null and bg_val == null
		var base_fg := ink if fg_val == null else _hex_color(fg_val, ink)
		var bg := background if bg_val == null else _hex_color(bg_val, background)
		if flags & 16:
			var swap := base_fg
			base_fg = bg
			bg = swap
		var explicit := fg_val != null or bg_val != null or (flags & 16) != 0
		var dim := (flags & 4) != 0
		var plain_fg := base_fg.lerp(bg, 0.5) if dim else base_fg
		var contrast_fg := contrast.paint(base_fg, bg, "A", dim, explicit) \
			if contrast and (explicit or dim) else plain_fg
		var style_flags := flags & 3
		var invisible := (flags & 32) != 0
		var underlined := (flags & 0x700) != 0

		if single_w > 0:
			var w := mini(single_w, cols - start_x)
			cell_width[start_x] = w
			if w == 2:
				cell_width[start_x + 1] = 0
			if plain and (text.is_empty() or text == " "):
				continue
			var visible_ink := not invisible and not text.is_empty() and (text != " " or underlined)
			var fg := contrast_fg if (visible_ink and not Contrast._drawing(text)) else plain_fg
			cell_text[start_x] = text
			cell_fg[start_x] = fg
			cell_bg[start_x] = bg
			cell_flags[start_x] = flags
			if bg != background:
				_push_bg(out, start_x, w, bg)
			if underlined:
				_push_ul(out, start_x, w, fg)
			if not invisible and not text.is_empty() and text != " ":
				out.tx_x.append(start_x); out.tx_s.append(text); out.tx_c.append(fg); out.tx_f.append(style_flags); out.tx_ascii.append(0)
			continue

		var count := mini(text.length(), cols - start_x)
		if count <= 0:
			continue
		if bg != background:
			_push_bg(out, start_x, count, bg)
		var uniform_ul := underlined and contrast_fg == plain_fg
		if uniform_ul:
			_push_ul(out, start_x, count, plain_fg if invisible else contrast_fg)

		var ascii_start := -1
		for i in count:
			var x := start_x + i
			var code := text.unicode_at(i)
			var is_space := code == 32
			if plain and is_space:
				if ascii_start >= 0:
					_push_ascii(out, start_x + ascii_start, text.substr(ascii_start, i - ascii_start), contrast_fg, style_flags)
					ascii_start = -1
				continue
			var ch := text.substr(i, 1)
			cell_text[x] = ch
			var fg := contrast_fg
			if not plain:
				var is_draw := (code >= 0x2500 and code <= 0x259f and (code < 0x2571 or code > 0x2573)) \
					or (code >= 0xe0a4 and code <= 0xe0d6)
				fg = plain_fg if (invisible or is_draw or (is_space and not underlined)) else contrast_fg
				cell_fg[x] = fg
				cell_bg[x] = bg
				cell_flags[x] = flags
				if underlined and not uniform_ul:
					_push_ul(out, x, 1, fg)
			if not invisible and code >= 33 and code <= 126:
				if ascii_start < 0:
					ascii_start = i
				continue
			if ascii_start >= 0:
				_push_ascii(out, start_x + ascii_start, text.substr(ascii_start, i - ascii_start), contrast_fg, style_flags)
				ascii_start = -1
			if not invisible and not is_space:
				out.tx_x.append(x); out.tx_s.append(ch); out.tx_c.append(fg); out.tx_f.append(style_flags); out.tx_ascii.append(0)
		if ascii_start >= 0:
			_push_ascii(out, start_x + ascii_start, text.substr(ascii_start, count - ascii_start), contrast_fg, style_flags)

	out.cell_text = cell_text; out.cell_fg = cell_fg; out.cell_bg = cell_bg; out.cell_flags = cell_flags; out.cell_width = cell_width
	out.has_text = not out.tx_x.is_empty()
	return out


static func safe_url(url: String) -> bool:
	if url.is_empty() or url.length() > MAX_URL_LENGTH:
		return false
	var lower := url.to_lower()
	var prefix_len := 0
	if lower.begins_with("https://"):
		prefix_len = 8
	elif lower.begins_with("http://"):
		prefix_len = 7
	else:
		return false
	if url.length() <= prefix_len:
		return false
	var first_host := url.unicode_at(prefix_len)
	if first_host == 47 or first_host == 63 or first_host == 35:
		return false
	for i in url.length():
		var code := url.unicode_at(i)
		if code <= 0x20 or (code >= 0x7f and code <= 0x9f) or code == 0x00a0 or code == 0x1680 \
			or (code >= 0x2000 and code <= 0x200a) or code == 0x2028 or code == 0x2029 \
			or code == 0x202f or code == 0x205f or code == 0x3000 or code == 0xfeff:
			return false
	return true


## A path from the root, the home folder or a Windows drive on the agent's PC. Never something to open here.
static func safe_path(path: String) -> bool:
	return path.length() <= MAX_URL_LENGTH and (_file_path.search(path) != null or _relative_path.search(path) != null)


## Links on a row, each with the `url` or the `path` it opens. Which one is the companion's word, never a guess.
## A path may come with the `line` named after it.
static func _parse_row_links(raw_links: Variant, cols: int) -> Array:
	if not (raw_links is Array) or cols <= 0:
		return []
	var items: Array = raw_links
	if items.is_empty():
		return []
	var out: Array = []
	for item: Variant in items:
		if not (item is Array):
			continue
		var tuple: Array = item
		if tuple.size() != 3 and not (tuple.size() in [4, 5] and tuple[3] is String and tuple[3] == "file"):
			continue
		var line := 0
		if tuple.size() == 5:
			if not (tuple[4] is int or tuple[4] is float) or tuple[4] < 1:
				continue
			line = tuple[4]
		if not (tuple[0] is int or tuple[0] is float) or not (tuple[1] is int or tuple[1] is float) or not (tuple[2] is String):
			continue
		var start_col: int = tuple[0]
		var end_col: int = tuple[1]
		end_col = mini(end_col, cols)
		var target: String = tuple[2]
		var kind := "url" if tuple.size() == 3 else "path"
		if start_col < 0 or end_col <= start_col or start_col >= cols or not (safe_url(target) if kind == "url" else safe_path(target)):
			continue
		var link := {"start": start_col, "end": end_col, kind: target}
		if line:
			link["line"] = line
		out.append(link)
	return out


func link_at(cell: Vector2i) -> Dictionary:
	if cell.y < 0 or cell.y >= _row_links.size() or cell.x < 0 or cell.x >= grid_size.x:
		return {}
	var matched: Dictionary = {}
	for raw_span: Variant in _row_links[cell.y]:
		var span: Dictionary = raw_span
		var start_col: int = span.start
		var end_col: int = span.end
		if cell.x >= start_col and cell.x < end_col:
			matched = span
			break
	if matched.is_empty():
		return {}
	var kind := "path" if matched.has("path") else "url"
	var target: String = matched[kind]
	if not (safe_url(target) if kind == "url" else safe_path(target)):
		return {}
	var m_start: int = matched.start
	var m_end: int = matched.end
	var spans: Array[Dictionary] = [{"row": cell.y, "start": m_start, "end": m_end}]
	var cur_row := cell.y
	var cur_start := m_start
	while cur_start == 0 and cur_row > 0:
		var prev_row := cur_row - 1
		var found: Dictionary = {}
		for raw_span: Variant in _row_links[prev_row]:
			var span: Dictionary = raw_span
			var s_end: int = span.end
			if s_end == grid_size.x and span.get(kind) == target and span.get("line") == matched.get("line"):
				found = span
				break
		if found.is_empty():
			break
		var f_start: int = found.start
		var f_end: int = found.end
		spans.push_front({"row": prev_row, "start": f_start, "end": f_end})
		cur_row = prev_row
		cur_start = f_start
	cur_row = cell.y
	var cur_end := m_end
	while cur_end == grid_size.x and cur_row + 1 < _row_links.size():
		var next_row := cur_row + 1
		var found: Dictionary = {}
		for raw_span: Variant in _row_links[next_row]:
			var span: Dictionary = raw_span
			var s_start: int = span.start
			if s_start == 0 and span.get(kind) == target and span.get("line") == matched.get("line"):
				found = span
				break
		if found.is_empty():
			break
		var f_start: int = found.start
		var f_end: int = found.end
		spans.append({"row": next_row, "start": f_start, "end": f_end})
		cur_row = next_row
		cur_end = f_end
	var link := {kind: target, "spans": spans}
	if matched.has("line"):
		link["line"] = matched.line
	return link


static func _parse_images(raw: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not raw is Array:
		return out
	for item: Variant in raw:
		if not item is Array:
			continue
		var tuple: Array = item
		if tuple.size() != 11:
			continue
		var p := PackedFloat64Array()
		for i in tuple.size():
			if not (tuple[i] is int or tuple[i] is float):
				break
			var n: float = tuple[i]
			if not is_finite(n) or ((i < 3 or i > 6) and n != floorf(n)):
				break
			p.append(n)
		if p.size() != 11 or p[0] < 0 or p[0] > 0xffffffff or p[1] < 0 or p[1] > 2 or p[7] < 0 or p[8] < 0:
			continue
		var rect := Rect2(p[3], p[4], p[5], p[6])
		var src := Rect2(p[7], p[8], p[9], p[10])
		if rect.is_finite() and rect.has_area() and src.is_finite() and src.has_area():
			out.append({"key":int(p[0]), "layer":int(p[1]), "rect":rect, "src":src})
	return out


static func compile_frame(frame: Dictionary, fallback_cols := 0) -> void:
	if frame.has("images"):
		frame["_compiled_images"] = _parse_images(frame.images)
	# Workers can finish out of order. Resolve each patch from its own header.
	var defaults: Dictionary = frame.get("defaults", {})
	var ink := _hex_color(defaults.get("fg"), INK)
	var background := _hex_color(defaults.get("bg"), PAPER)
	var contrast := Contrast.new() if not defaults.is_empty() else null
	var kind: String = str(frame.get("type", ""))
	if kind == "desk.terminal.grid":
		if not (frame.has("cols") and frame.has("rows")):
			return
		var cols: int = frame.cols
		var rows: int = frame.rows
		var compiled: Array[CompiledRow] = []
		compiled.resize(rows)
		var compiled_links: Array[Array] = []
		compiled_links.resize(rows)
		var raw_links: Variant = frame.get("links")
		var grid_links: Array = raw_links if raw_links is Array else []
		for y in rows:
			compiled_links[y] = _parse_row_links(grid_links[y], cols) if y < grid_links.size() else []
		var raw_runs: Variant = frame.get("runs")
		if raw_runs is Array:
			var grid_runs: Array = raw_runs
			for y in rows:
				var row_runs: Array = grid_runs[y] if y < grid_runs.size() else []
				compiled[y] = compile_row_runs(row_runs, cols, ink, background, contrast)
			frame["_compiled_grid"] = compiled
			frame["_compiled_grid_links"] = compiled_links
			return
		var raw_cells: Variant = frame.get("cells")
		if not (raw_cells is Array):
			return
		var cells: Array = raw_cells
		for y in rows:
			compiled[y] = compile_row(cells.slice(y * cols, (y + 1) * cols), ink, background, contrast)
		frame["_compiled_grid"] = compiled
		frame["_compiled_grid_links"] = compiled_links
	elif kind == "desk.terminal.rows":
		var raw_rows: Variant = frame.get("rows")
		if not (raw_rows is Array):
			return
		var rows_arr: Array = raw_rows
		var row_cols: int = frame.get("cols", fallback_cols)
		var compiled_rows: Array[CompiledRow] = []
		var compiled_row_links: Array[Array] = []
		var row_indices := PackedInt32Array()
		compiled_rows.resize(rows_arr.size())
		compiled_row_links.resize(rows_arr.size())
		row_indices.resize(rows_arr.size())
		for i in rows_arr.size():
			var row: Dictionary = rows_arr[i]
			row_indices[i] = row.index
			var cols_for_links := row_cols
			if row.has("runs"):
				if row_cols <= 0:
					return
				var row_runs: Array = row.runs
				compiled_rows[i] = compile_row_runs(row_runs, row_cols, ink, background, contrast)
			else:
				var row_cells: Array = row.cells
				cols_for_links = row_cells.size()
				compiled_rows[i] = compile_row(row_cells, ink, background, contrast)
			compiled_row_links[i] = _parse_row_links(row.get("links"), cols_for_links)
		frame["_compiled_indices"] = row_indices
		frame["_compiled_rows"] = compiled_rows
		frame["_compiled_row_links"] = compiled_row_links


static func _hex_color(value: Variant, fallback: Color) -> Color:
	if value == null:
		return fallback
	var rgb: int = value
	return Color.hex((rgb << 8) | 255)


func receive_image(image_key: int, image: Image) -> void:
	_image_textures[image_key] = ImageTexture.create_from_image(image)
	var visible := false
	for p in _placements:
		if p.key == image_key:
			_image_layers[p.layer].queue_redraw()
			visible = true
	if visible:
		_paint()


func _replace_images(frame: Dictionary) -> void:
	_placements = frame.get("_compiled_images", [] as Array[Dictionary])
	var keys := {}
	var layers := {}
	for p in _placements:
		keys[p.key] = true
		layers[p.layer] = true
	for key: int in _image_textures.keys():
		if not keys.has(key):
			_image_textures.erase(key)
	# Only the middle layer requires a separate pass for cell backgrounds.
	if _pen.split != layers.has(1):
		_pen.split = layers.has(1)
		for line in _lines:
			line.queue_redraw()
	for layer in 3:
		if layers.has(layer):
			if not _image_layers.has(layer):
				var node := Node2D.new()
				node.z_index = 2 if layer == 2 else layer - 1
				node.draw.connect(_draw_image_layer.bind(layer))
				_image_layers[layer] = node
				add_child(node)
			_image_layers[layer].queue_redraw()
		elif _image_layers.has(layer):
			_image_layers[layer].free()
			_image_layers.erase(layer)


func _draw_image_layer(layer: int) -> void:
	var canvas := _image_layers[layer]
	if layer == 1:
		for line in _lines:
			_pen.draw_background(canvas, line.transform, line.data, Vector2i(0, grid_size.x), Color.WHITE)
		canvas.draw_set_transform_matrix(Transform2D.IDENTITY)
	var win := Rect2i(Vector2i.ZERO, grid_size)
	var cells := Rect2(source(win).position, Vector2(cell_size))
	draw_images(canvas, cells, image_regions(Rect2(win)), layer, Color.WHITE)


# Cell-space regions own their textures so a fold survives a focus change.
func image_regions(window: Rect2, footer := Rect2()) -> Array[Dictionary]:
	var regions: Array[Dictionary] = []
	for p in _placements:
		var texture: ImageTexture = _image_textures.get(p.key)
		var src: Rect2 = p.src
		if not texture or not Rect2(Vector2.ZERO, texture.get_size()).encloses(src):
			continue
		var rect: Rect2 = p.rect
		var ratio := src.size / rect.size
		for bounds: Rect2 in [window, footer]:
			var part := rect.intersection(bounds)
			if not part.has_area():
				continue
			var pixels := Rect2(src.position + (part.position - rect.position) * ratio, part.size * ratio)
			part.position -= bounds.position
			if bounds == footer:
				part.position.y += window.size.y
			regions.append({"texture":texture, "layer":p.layer, "rect":part, "src":pixels})
	return regions


static func draw_images(canvas: CanvasItem, cells: Rect2, images: Array[Dictionary], layer: int, tint: Color) -> void:
	for region in images:
		if region.layer == layer:
			var rect: Rect2 = region.rect
			var dst := Rect2(cells.position + rect.position * cells.size, rect.size * cells.size)
			var texture: ImageTexture = region.texture
			var src: Rect2 = region.src
			canvas.draw_texture_rect_region(texture, dst, src, tint)


func receive(frame: Dictionary) -> void:
	if frame.type == "desk.terminal.status":
		_clear_grid(false, true)
		if str(frame.message).is_empty():
			return
		_load_fonts()
		size = Vector2i(1920, 1080)
		_notice.size = size
		_notice.text = frame.message
		if is_instance_valid(_surface):
			_surface.material_override = _active_material()
	elif frame.type == "desk.terminal.grid" and frame.seq > _seq:
		var cols: int = frame.cols
		var rows: int = frame.rows
		_clear_grid(grid_size == Vector2i(cols, rows), true, true)
		_load_fonts()
		_seq = frame.seq
		grid_size = Vector2i(cols, rows)
		grid_fixed = frame.get("fixed", false) == true
		# Round up to whole rows. Reserve the side bearings in the texture too,
		# so even overhanging ink is painted before the glass samples it.
		_width_rows = ceili(framing_cols * BLOCK.y / BLOCK.x)
		_texture_rows = rows
		var min_unit := 160
		if rows <= _width_rows:
			# Reserve one wheel step of blank paper. Grow the minimum raster
			# with it so the extra margin doesn't cost glyph resolution.
			_texture_rows = roundi(_width_rows * ZOOM_STEP)
			min_unit = ceili(min_unit * float(_texture_rows) / _width_rows)
		# Keep the dense raster, capped at 5120 × 2880 even for 500 rows.
		var unit := clampi(ceili(_texture_rows * 22.0 / 9), min_unit, MAX_UNIT)
		# Size the raster for native columns, not the extra paper around them.
		var pitch := mini(17, ceili(1920.0 / (cols * SIDE_PADDING)))
		var sharp_unit := mini(256, ceili(_texture_rows * pitch * 2.0 / 9))
		size = Vector2i(16, 9) * maxi(unit, sharp_unit)
		var width := floori(size.y / (2.0 * _texture_rows))
		cell_size = Vector2i(width, width * 2)
		var origin := ((size - cell_size * grid_size) * 0.5).floor()
		var defaults: Dictionary = frame.get("defaults", {})
		_background.color = _hex_color(defaults.get("bg"), PAPER)
		_marker = _hex_color(defaults.get("cursor"), Color.TRANSPARENT)
		_pen = Pen.new(cell_size, _fonts, _marker, paper)
		if not frame.has("_compiled_grid"):
			frame = frame.duplicate()
			compile_frame(frame)
		var compiled: Array = frame._compiled_grid
		var compiled_links: Array = frame.get("_compiled_grid_links", [])
		_row_links.resize(rows)
		# Reuse row nodes; allocate only the extras and free only the excess.
		while _lines.size() > rows:
			var excess: Line = _lines.pop_back()
			excess.free()
		var reused := _lines.size()
		for y in rows:
			_row_links[y] = compiled_links[y] if y < compiled_links.size() else []
			var line: Line
			if y < reused:
				line = _lines[y]
				line.caret = {}
				line.queue_redraw()
			else:
				line = Line.new()
				line.z_index = 1
				_lines.append(line)
				add_child(line)
			line.position = origin + Vector2(0, y * cell_size.y)
			line.pen = _pen
			line.data = compiled[y]
		if frame.has("images") or not _placements.is_empty() or not _image_textures.is_empty():
			_replace_images(frame)
	elif frame.type == "desk.terminal.rows" and not _lines.is_empty() and frame.seq == _seq + 1:
		_seq = frame.seq
		if not frame.has("_compiled_rows"):
			frame = frame.duplicate()
			compile_frame(frame, grid_size.x)
		var compiled: Array = frame._compiled_rows
		var compiled_row_links: Array = frame.get("_compiled_row_links", [])
		var indices: PackedInt32Array = frame._compiled_indices
		for i in indices.size():
			var row_idx := indices[i]
			var line := _lines[row_idx]
			line.data = compiled[i]
			line.mark_dirty()
			if row_idx >= 0 and row_idx < _row_links.size():
				_row_links[row_idx] = compiled_row_links[i] if i < compiled_row_links.size() else []
		if frame.has("images"):
			_replace_images(frame)
		elif _pen.split and not indices.is_empty():
			_image_layers[1].queue_redraw()
	else:
		return
	if frame.has("mouse"):
		mouse_tracking = frame.mouse == true
	if frame.has("alternate"):
		alternate_screen = frame.alternate == true
	var prev_cursor := cursor
	var next_cursor: Variant = frame.get("cursor")
	if next_cursor is Dictionary:
		var next_dict: Dictionary = next_cursor
		cursor = next_dict.duplicate()
	else:
		cursor = {}
	if frame.type == "desk.terminal.grid":
		if cursor.get("visible", false):
			var cy: int = cursor.get("y", -1)
			if cy >= 0 and cy < _lines.size():
				_lines[cy].caret = cursor
	elif frame.type == "desk.terminal.rows" and not _same_cursor(prev_cursor, cursor):
		var patched: PackedInt32Array = frame._compiled_indices
		var old_y: int = prev_cursor.get("y", -1) if prev_cursor.get("visible", false) else -1
		var new_y: int = cursor.get("y", -1) if cursor.get("visible", false) else -1
		if old_y >= 0 and old_y < _lines.size() and old_y != new_y:
			_lines[old_y].caret = {}
			if not patched.has(old_y):
				_lines[old_y].mark_dirty()
		if new_y >= 0 and new_y < _lines.size():
			_lines[new_y].caret = cursor
			if not patched.has(new_y):
				_lines[new_y].mark_dirty()
	frame_monitor()
	_background.size = size
	_paint()
	if frame.type == "desk.terminal.grid" and is_inside_tree():
		_warm_paint(_generation, _seq)


func layout(crop: Crop, span: Vector2i, default_scale: bool) -> void:
	crop.footer_rows = 0
	if not crop.following:
		crop.layout(grid_size, span, Vector2i.ZERO)
		return
	var footer_top := _caret_or_tail(crop, span)
	var footer_start := grid_size.y - MAX_FOOTER_ROWS
	if footer_top < footer_start or span.y == grid_size.y:
		return
	# Look at retained ink, not the last dirty row (often just a spinner).
	var footer_lines := 0
	var body := -1
	for y in range(grid_size.y - 1, -1, -1):
		var line := _lines[y]
		if y >= footer_start:
			if line.has_text:
				footer_lines += 1
			if line.painted:
				footer_top = mini(footer_top, y)
		elif line.painted:
			if line.has_text:
				body = y
			break
	if body < 0 or footer_top - body - 1 < MIN_GAP_ROWS:
		return
	var footer_rows := grid_size.y - footer_top
	if not default_scale or footer_lines < 2 or span.y <= footer_rows:
		return
	for p in _placements:
		var rect: Rect2 = p.rect
		if rect.position.y < footer_top and rect.end.y > body + 1:
			return
	var bottom := grid_size.y - span.y
	for y in bottom:
		if not _lines[y].painted:
			continue
		# Preserve the usual context above the body. Reach the contiguous
		# bottom crop before the gap becomes too small to count as detached.
		var context := mini(floori(span.y * 0.75), span.y - footer_rows - MIN_GAP_ROWS)
		crop.window.position.y = clampi(body - maxi(0, context), 0, bottom)
		if crop.window.position.y < bottom:
			crop.footer_rows = footer_rows
		return
	# All the output and the prompt already fit together.
	crop.window.position.y = bottom


func _caret_or_tail(crop: Crop, span: Vector2i) -> int:
	var point := Vector2i(0, grid_size.y - 1)
	if cursor.get("visible", false):
		point.x = cursor.x
		point.y = cursor.y
		crop.layout(grid_size, span, point)
		# A visible caret can be parked over entirely blank rows. Keep it
		# whenever its crop shows text, even if the caret row itself is empty.
		if span == grid_size or _has_text(crop.window):
			return point.y
	for y in range(_lines.size() - 1, -1, -1):
		if _lines[y].has_text:
			_follow_line(crop, span, y)
			return y
	crop.layout(grid_size, span, point)
	return point.y


func _follow_line(crop: Crop, span: Vector2i, y: int) -> void:
	crop.layout(grid_size, span, Vector2i(0, y))
	# Keep column one unless zoom would put all the ink off the right edge.
	if span.x < grid_size.x and not _has_text(crop.window):
		crop.layout(grid_size, span, Vector2i(_lines[y].data.tx_x[0], y))


func _has_text(window: Rect2i) -> bool:
	for y in range(window.position.y, window.end.y):
		var data := _lines[y].data
		if not data.has_text or data.tx_x[0] >= window.end.x:
			continue
		if data.tx_x[0] >= window.position.x:
			return true
		# Draw runs are sorted and disjoint. The last one starting before
		# the right edge may cross the left edge, even for a wide glyph.
		var i := data.tx_x.bsearch(window.end.x) - 1
		var x := data.tx_x[i]
		var width := data.tx_s[i].length() if data.tx_ascii[i] else data.cell_width[x]
		if x + width > window.position.x:
			return true
	return false


func source(window: Rect2i) -> Rect2:
	var origin := ((size - cell_size * grid_size) * 0.5).floor()
	return Rect2(origin + Vector2(window.position * cell_size), Vector2(window.size * cell_size))


func frame_monitor(zoom := 0) -> void:
	if grid_size == Vector2i.ZERO:
		return
	# Step from the padded frame, not the amount of ink inside it. Keep the
	# step index so reversing the wheel undoes whole-row rounding exactly.
	var zoom_out := ceili(log((_texture_rows - 0.5) / _width_rows) / log(ZOOM_STEP))
	var zoom_in := floori(log(float(_width_rows) / BLOCK.y) / log(ZOOM_STEP))
	_zoom = clampi(_zoom + zoom, -zoom_out, zoom_in)
	var rows := mini(roundi(_width_rows / pow(ZOOM_STEP, _zoom)), _texture_rows)
	var span := Vector2i(rows * BLOCK.x / BLOCK.y, rows)
	layout(monitor, span.min(grid_size), _zoom == 0)
	var region := source(monitor.window)
	var extent := Vector2(BLOCK * cell_size) * (rows / float(BLOCK.y))
	# The pixel-aligned grid origin can put an odd-width line half a pixel left of center.
	var offset := (region.get_center() - extent * 0.5).maxf(0) / Vector2(size)
	var scale := extent / Vector2(size)
	_glass.uv1_offset = Vector3(offset.x, offset.y, 0)
	_glass.uv1_scale = Vector3(scale.x, scale.y, 1)
	if monitor.footer_rows:
		_split.set_shader_parameter(&"offset", offset)
		_split.set_shader_parameter(&"scale", scale)
		_split.set_shader_parameter(&"seam", 1.0 - float(monitor.footer_rows) / rows)
		_split.set_shader_parameter(&"skip_rows", float(grid_size.y - monitor.window.end.y) * cell_size.y / size.y)
	if is_instance_valid(_surface):
		_surface.material_override = _active_material()


# Both displays inspect the same retained rows, but keep independent framing.
class Crop:
	var window := Rect2i()
	# Replace this many bottom rows of the window with the end of the grid.
	var footer_rows := 0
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
	if _obscured:
		_texture_dirty = true
	else:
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


static func _same_cursor(a: Dictionary, b: Dictionary) -> bool:
	var av: bool = a.get("visible", false)
	var bv: bool = b.get("visible", false)
	if not av and not bv:
		return true
	return av == bv and a.get("x", -1) == b.get("x", -1) and a.get("y", -1) == b.get("y", -1) \
		and a.get("style", "block") == b.get("style", "block") and a.get("wideTail", false) == b.get("wideTail", false)


class CompiledRow extends RefCounted:
	var bg_x := PackedInt32Array()
	var bg_w := PackedInt32Array()
	var bg_c := PackedColorArray()
	var tx_x := PackedInt32Array()
	var tx_s := PackedStringArray()
	var tx_c := PackedColorArray()
	var tx_f := PackedInt32Array()
	var tx_ascii := PackedByteArray()
	var ul_x := PackedInt32Array()
	var ul_w := PackedInt32Array()
	var ul_c := PackedColorArray()
	var cell_text := PackedStringArray()
	var cell_fg := PackedColorArray()
	var cell_bg := PackedColorArray()
	var cell_flags := PackedInt32Array()
	var cell_width := PackedByteArray()
	var has_text := false


# Retain draw lists per row; cursor motion only invalidates the two affected rows.
class Line extends Node2D:
	var pen: Pen
	var data: CompiledRow
	var caret: Dictionary
	var redraws := 0
	var has_text: bool:
		get: return data != null and data.has_text

	func mark_dirty() -> void:
		redraws += 1
		queue_redraw()
	var painted: bool:
		get: return has_text or not data.bg_x.is_empty() or not data.ul_x.is_empty()
	var cells: Array:
		get:
			if not data:
				return []
			var out: Array = []
			var n := data.cell_text.size()
			out.resize(n)
			for i in n:
				out[i] = {"text": data.cell_text[i], "width": data.cell_width[i], "flags": data.cell_flags[i]}
			return out

	func _draw() -> void:
		if data:
			pen.draw_row(self, Transform2D.IDENTITY, data, caret)


# How rows are drawn at one cell size: the monitor texture and both 2D
# displays share this, so colors and glyph layout always match.
class Pen extends RefCounted:
	var cell: Vector2
	var fonts: Array[FontVariation]
	var marker: Color
	var paper: Color
	var px: int
	var baseline: float
	var mono_adv := 0.0
	var mono_scale := 1.0
	var exact_mono := false
	# Underline, bar and hollow strokes. Screens scale them to the cell.
	var stroke := 3.0
	var under: float
	var contrast := false
	var split := false

	func _init(cell_size: Vector2, font_pair: Array[FontVariation], cursor_marker: Color, background: Color, native := false) -> void:
		cell = cell_size
		fonts = font_pair
		marker = cursor_marker
		paper = background
		px = roundi(cell.x / 0.6)
		baseline = roundf(cell.y * 0.81)
		under = cell.y - 4
		if native:
			stroke = maxf(1.0, roundf(cell.y * 0.07))
			under = cell.y - stroke - maxf(1.0, floorf(cell.y * 0.06))
		# Measure a whole run: shaped runs can drift from one glyph's advance.
		var probe := TextLine.new()
		probe.add_string("A".repeat(100), fonts[0], px)
		var adv := probe.get_line_width() / 100.0
		if adv > 0.0:
			mono_adv = adv
			mono_scale = 1.0 if absf(adv - cell.x) < 0.05 else cell.x / adv
			exact_mono = absf(adv * mono_scale - cell.x) < 0.05

	func _ink(color: Color, tint: Color) -> Color:
		if contrast:
			# Same curve as the monitor's high contrast filter.
			color = Color(smoothstep(0.12, 0.72, color.r), smoothstep(0.12, 0.72, color.g),
				smoothstep(0.12, 0.72, color.b), color.a)
		return color * tint

	func draw_background(canvas: CanvasItem, at: Transform2D, data: CompiledRow, cols: Vector2i, tint: Color) -> void:
		canvas.draw_set_transform_matrix(at)
		var bg_x := data.bg_x
		var bg_w := data.bg_w
		var bg_c := data.bg_c
		for i in bg_x.size():
			var x0 := maxi(bg_x[i], cols.x)
			var x1 := mini(bg_x[i] + bg_w[i], cols.y)
			if x1 > x0:
				canvas.draw_rect(Rect2(x0 * cell.x, 0, (x1 - x0) * cell.x, cell.y), _ink(bg_c[i], tint))

	# Draw one row with column 0's top-left at the origin of `at`, skipping
	# columns outside [cols.x, cols.y) so a crop never shows its neighbors.
	func draw_row(canvas: CanvasItem, at: Transform2D, data: CompiledRow, caret: Dictionary,
			cols := Vector2i(0, 1 << 30), tint := Color.WHITE, foreground_only := false) -> void:
		var cw := cell.x
		var first := cols.x
		var end := cols.y
		if split or foreground_only:
			canvas.draw_set_transform_matrix(at)
		else:
			draw_background(canvas, at, data, cols, tint)
		var tx_x := data.tx_x
		var tx_s := data.tx_s
		var tx_c := data.tx_c
		var tx_f := data.tx_f
		var tx_ascii := data.tx_ascii
		var scaled := false
		var needs_scale := exact_mono and mono_scale != 1.0
		var squeeze := at * Transform2D(0.0, Vector2(mono_scale, 1.0), 0.0, Vector2.ZERO)
		for i in tx_x.size():
			var start := tx_x[i]
			var run := tx_s[i]
			if tx_ascii[i]:
				var x0 := maxi(start, first)
				var x1 := mini(start + run.length(), end)
				if x1 <= x0:
					continue
				if x0 != start or x1 != start + run.length():
					run = run.substr(x0 - start, x1 - x0)
					start = x0
			elif start < first or start >= end:
				continue
			var style := tx_f[i]
			var font := fonts[(style >> 1) & 1]
			var fg := _ink(tx_c[i], tint)
			var bold := (style & 1) != 0
			if exact_mono or run.length() == 1 or tx_ascii[i] == 0:
				var use_scale := needs_scale and tx_ascii[i] != 0 and run.length() > 1
				if use_scale != scaled:
					canvas.draw_set_transform_matrix(squeeze if use_scale else at)
					scaled = use_scale
				var pos := Vector2(start * (mono_adv if use_scale else cw), baseline)
				canvas.draw_string(font, pos, run, HORIZONTAL_ALIGNMENT_LEFT, -1, px, fg)
				# Emboldening the MSDF outline folds narrow counters on m and w.
				if bold:
					canvas.draw_string(font, pos + Vector2(1.0 / mono_scale if use_scale else 1.0, 0.0), run, HORIZONTAL_ALIGNMENT_LEFT, -1, px, fg)
			else:
				if scaled:
					canvas.draw_set_transform_matrix(at)
					scaled = false
				for k in run.length():
					var pos := Vector2((start + k) * cw, baseline)
					var ch_str := run.substr(k, 1)
					canvas.draw_string(font, pos, ch_str, HORIZONTAL_ALIGNMENT_LEFT, -1, px, fg)
					if bold:
						canvas.draw_string(font, pos + Vector2.RIGHT, ch_str, HORIZONTAL_ALIGNMENT_LEFT, -1, px, fg)
		if scaled:
			canvas.draw_set_transform_matrix(at)

		var ul_x := data.ul_x
		var ul_w := data.ul_w
		var ul_c := data.ul_c
		for i in ul_x.size():
			var x0 := maxi(ul_x[i], first)
			var x1 := mini(ul_x[i] + ul_w[i], end)
			if x1 > x0:
				canvas.draw_rect(Rect2(x0 * cw, under, (x1 - x0) * cw, stroke), _ink(ul_c[i], tint))

		_draw_caret(canvas, data, caret, first, end, tint)
		canvas.draw_set_transform_matrix(Transform2D.IDENTITY)

	func _draw_caret(canvas: CanvasItem, data: CompiledRow, caret: Dictionary, first: int, end: int, tint: Color) -> void:
		if caret.is_empty():
			return
		var cx: int = caret.get("x", -1)
		if caret.get("wideTail", false):
			cx -= 1
		if cx < 0 or cx >= data.cell_width.size() or cx < first or cx >= end:
			return
		var width := data.cell_width[cx]
		if width == 0:
			return
		var cw := cell.x
		var ch := cell.y
		var shape: String = caret.get("style", "block")
		var rect := Rect2(cx * cw, 0, cw * width, ch)
		# Without a viewer theme, retain the original per-cell inversion.
		var fg := _ink(data.cell_fg[cx] if marker == Color.TRANSPARENT else marker, tint)
		var flags := data.cell_flags[cx]
		if shape == "block":
			var block_fg := _ink(data.cell_bg[cx] if marker == Color.TRANSPARENT else paper, tint)
			canvas.draw_rect(rect, fg)
			var text := data.cell_text[cx]
			if not (flags & 32) and not text.is_empty() and text != " ":
				var font := fonts[(flags >> 1) & 1]
				var pos := Vector2(rect.position.x, baseline)
				canvas.draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, block_fg)
				if flags & 1:
					canvas.draw_string(font, pos + Vector2.RIGHT, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, block_fg)
			if flags & 0x700:
				canvas.draw_rect(Rect2(rect.position.x, under, rect.size.x, stroke), block_fg)
		elif shape == "underline":
			canvas.draw_rect(Rect2(rect.position.x, under, rect.size.x, stroke), fg)
		elif shape == "bar":
			canvas.draw_rect(Rect2(rect.position, Vector2(stroke, ch)), fg)
		elif shape == "hollow":
			canvas.draw_rect(rect, fg, false, 2)
