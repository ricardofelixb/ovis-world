extends Node3D

# One set of bent letters per workspace, repeated at three scales. Coordinates
# mark the inside faces of the mullions, not the glass behind them.
const COLORS: Array[Color] = [Color("11ffaa"), Color("109aff"), Color("aa45ff")]
const WINDOWS: Array[float] = [7.5, -7.5, -24.0]
var _letters := TextMesh.new()
var _faces: Dictionary[MeshInstance3D, Vector2] = {}
var _ink := StandardMaterial3D.new()


func _init(index: int) -> void:
	name = "Neon%d" % (index + 1)
	visible = false
	_ink.albedo_color = Color("17202b")
	_ink.roughness = 0.7
	var tube := StandardMaterial3D.new()
	tube.albedo_color = COLORS[index]
	tube.emission_enabled = true
	tube.emission = COLORS[index]
	tube.emission_energy_multiplier = 14.0
	_letters.material = tube
	_letters.font = ThemeDB.fallback_font
	_letters.font_size = 64
	_letters.depth = 0.025
	# Left to right above the directory follows the actual west-to-east plan.
	_mount(Vector3((1 - index) * 2.65, 3.0, -6.855), 0, Vector2(2.55, 0.69))
	_mount(Vector3(WINDOWS[index], 2.55, -6.855), 0, Vector2(4.28, 0.92))
	match index:
		0: _mount(Vector3(17.855, 2.55, 3.75), -PI/2, Vector2(4.28, 0.92))
		1: _mount(Vector3(-3.175, 2.47, 1.767), PI/2, Vector2(3.2, 0.78))
		2: _mount(Vector3(-18.425, 2.47, 5.9), PI/2, Vector2(1.68, 0.6))


func _mount(at: Vector3, yaw: float, size: Vector2) -> void:
	var panel := MeshInstance3D.new()
	var backing := BoxMesh.new()
	backing.size = Vector3(size.x, size.y, 0.05)
	backing.material = _ink
	panel.mesh = backing
	panel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	panel.rotation.y = yaw
	panel.position = at + panel.basis.z * 0.025
	add_child(panel)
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
	wash.light_energy = 3.5
	panel.add_child(wash)


func paint(title: String) -> void:
	if title == _letters.text:
		return
	_letters.text = title
	visible = not title.is_empty()
	if visible:
		var bounds := _letters.get_aabb()
		for face in _faces:
			var size := _faces[face]
			var fit := minf(size.x * 0.9 / maxf(bounds.size.x, 0.01), size.y * 0.65 / maxf(bounds.size.y, 0.45))
			face.scale = Vector3(fit, fit, 1)
			face.position = Vector3(0, 0, 0.06) - bounds.get_center() * face.scale
