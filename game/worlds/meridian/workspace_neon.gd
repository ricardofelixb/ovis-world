extends Node3D

# Share the same raised lettering across all three sightlines for a room.
const COLORS: Array[Color] = [Color("11ffaa"), Color("109aff"), Color("aa45ff")]
const BRASS := preload("brass.tres")
const FELT := preload("res://decor/finishes/felt.tres")
var _letters := TextMesh.new()
var _faces: Dictionary[MeshInstance3D, Vector2] = {}


func _init(index: int, plaque: Label3D) -> void:
	name = "Neon%d" % (index + 1)
	visible = false
	_shape_letters(COLORS[index])
	# West to east above the directory. Mount on the inside of the mullions,
	# not on the glass behind them. Leave the studio corner post clear.
	_mount(Vector3((1 - index) * 2.12, 3.0, -6.855), 0, Vector2(2.0, 0.69))
	var window := Vector2(4.28, 0.92)
	match index:
		0:
			_mount(Vector3(9, 2.55, -6.855), 0, window)
			_mount(Vector3(17.855, 2.55, 3.75), -PI / 2, window)
		1:
			_mount(Vector3(-11.675, 2.47, -4.3), PI / 2, window)
			_mount(Vector3(-3.175, 2.47, 0.5), PI / 2, Vector2(2.56, 0.72))
		2:
			_mount(Vector3(-24, 2.55, -6.855), 0, window)
			# Only the library header faces down the promenade. Seat the neon
			# inside its rim rather than crowding the narrow pane beside it.
			_mount(plaque.position + plaque.basis.z * 0.002, plaque.rotation.y, Vector2(2.46, 0.42))


func _shape_letters(color: Color) -> void:
	var tube := StandardMaterial3D.new()
	tube.albedo_color = color
	tube.emission_enabled = true
	tube.emission = color
	tube.emission_energy_multiplier = 6.5
	_letters.material = tube
	var typeface := FontVariation.new()
	typeface.base_font = ThemeDB.fallback_font
	typeface.spacing_glyph = 4
	_letters.font = typeface
	_letters.font_size = 64
	_letters.depth = 0.025


func _plate(size: Vector3, finish: Material) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = size
	box.material = finish
	var plate := MeshInstance3D.new()
	plate.mesh = box
	plate.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return plate


func _mount(at: Vector3, yaw: float, size: Vector2) -> void:
	var panel := _plate(Vector3(size.x, size.y, 0.05), BRASS)
	panel.rotation.y = yaw
	panel.position = at + panel.basis.z * 0.025
	add_child(panel)
	var inset := _plate(Vector3(size.x - 0.04, size.y - 0.04, 0.012), FELT)
	inset.position.z = 0.031
	panel.add_child(inset)
	var face := MeshInstance3D.new()
	face.mesh = _letters
	face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	panel.add_child(face)
	_faces[face] = size
	var wash := OmniLight3D.new()
	wash.light_color = (_letters.material as StandardMaterial3D).emission
	wash.light_bake_mode = Light3D.BAKE_DISABLED
	wash.light_specular = 0
	wash.light_volumetric_fog_energy = 0
	wash.omni_range = 1.8
	wash.position.z = 0.44
	wash.light_energy = 2.2
	panel.add_child(wash)


func paint(title: String) -> void:
	if title == _letters.text:
		return
	_letters.text = title
	visible = not title.is_empty()
	if not visible:
		return
	# Fit actual glyph extents, including descenders, without stretching short names.
	var bounds := _letters.get_aabb()
	for face in _faces:
		var size := _faces[face]
		var fit := minf(size.x * 0.86 / maxf(bounds.size.x, 0.01), size.y * 0.57 / maxf(bounds.size.y, 0.45))
		face.scale = Vector3(fit, fit, 1)
		face.position = Vector3(0, 0, 0.06) - bounds.get_center() * face.scale
