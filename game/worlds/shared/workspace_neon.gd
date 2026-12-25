extends Node3D

# Centres of uninterrupted panes on the north curtain wall (1.5 m grid).
const BAYS: Array[float] = [6.75, -6.75, -23.25]
const COLORS: Array[Color] = [Color("00ff73"), Color("007dff"), Color("ad00ff")]
const SIZE := Vector2i(768, 576)
const TEXT_WIDTH := 564
const TEXT_HEIGHT := 384
const FONT_SIZES := [240, 216, 184, 152, 128, 112, 96, 80, 72, 64, 56, 48, 40, 32]
var _mask := SubViewport.new()
var _letters := Label.new()
var _bar := Line2D.new()
var _blur := ShaderMaterial.new()
var _face := MeshInstance3D.new()


func _init(index: int, placement := Vector3.INF, color := Color.TRANSPARENT, yaw_deg := 0.0) -> void:
	name = "Neon%d" % (index + 1)
	position = Vector3(BAYS[index], 2.58, -6.96) if placement == Vector3.INF else placement
	rotation_degrees.y = yaw_deg
	visible = false
	_build_mask()
	var tint := color if color.a > 0.0 else COLORS[index % COLORS.size()]
	_mount(tint)


func _build_mask() -> void:
	_mask.disable_3d = true
	_mask.transparent_bg = true
	_mask.size = SIZE
	_mask.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_mask)
	var font := FontVariation.new()
	font.base_font = ThemeDB.fallback_font
	font.variation_transform = Transform2D(Vector2(1, 0.65), Vector2.DOWN, Vector2.ZERO)
	font.variation_embolden = -0.62
	_letters.add_theme_font_override("font", font)
	_letters.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_letters.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_letters.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# Separate channels let the shader interrupt the bar around descenders.
	_letters.modulate = Color.RED
	_bar.default_color = Color.GREEN
	_bar.begin_cap_mode = Line2D.LINE_CAP_ROUND
	_bar.end_cap_mode = Line2D.LINE_CAP_ROUND
	_mask.add_child(_bar)
	_mask.add_child(_letters)
	var bake := ColorRect.new()
	_blur.shader = preload("neon_mask.gdshader")
	bake.material = _blur
	bake.size = SIZE
	_mask.add_child(bake)


func _mount(color: Color) -> void:
	var tube := ShaderMaterial.new()
	tube.shader = preload("neon_tube.gdshader")
	tube.set_shader_parameter(&"mask", _mask.get_texture())
	tube.set_shader_parameter(&"tint", color)
	var quad := QuadMesh.new()
	quad.size = Vector2(1.18, 0.885)
	quad.material = tube
	_face.mesh = quad
	_face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_face)
	var wash := OmniLight3D.new()
	wash.light_color = color
	wash.light_bake_mode = Light3D.BAKE_DISABLED
	wash.light_specular = 0
	wash.light_volumetric_fog_energy = 0
	wash.omni_range = 1.4
	wash.position.z = 0.36
	wash.light_energy = 1.25
	# Cutaway hides the face at the end of the fade, including its wash.
	_face.add_child(wash)


func paint(title: String) -> void:
	if title == _letters.text:
		return
	_letters.text = title
	visible = not title.is_empty()
	if not visible:
		return
	var size := _fit_letters()
	var font := _letters.get_theme_font("font")
	var single := _letters.get_line_count() == 1
	var width: float = font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x if single else TEXT_WIDTH
	_letters.position = (Vector2(SIZE) - _letters.size) / 2 - Vector2(0.19, 0.12) * size
	_bar.width = maxf(4, size * 0.049)
	_bar.position = Vector2(SIZE.x / 2, _letters.position.y + _letters.size.y - size * 0.105)
	_bar.points = PackedVector2Array([Vector2(-width / 2, 0), Vector2(width / 2, 0)])
	_face.rotation.z = deg_to_rad(13 if single else 5)
	_face.scale.y = 1.12 if single else 1.0
	_blur.set_shader_parameter(&"radius", _bar.width)
	_mask.render_target_update_mode = SubViewport.UPDATE_ONCE


func _fit_letters() -> int:
	# Keep short names on one line. Wrap longer names before the tubes get too thin.
	for pixels: int in FONT_SIZES:
		_letters.add_theme_font_size_override("font_size", pixels)
		_letters.add_theme_constant_override("line_spacing", -pixels / 5)
		_letters.size = Vector2(TEXT_WIDTH, 0)
		if _letters.size.y <= TEXT_HEIGHT and (_letters.get_line_count() == 1 or _letters.text.length() > 10):
			break
	return _letters.get_theme_font_size("font_size")
