extends Node3D

## A thin aluminum laptop on the pet's lap, facing the pet. The screen is the
## lounge's own monitor_surface, where the terminal mounts, and rides the lid.
## The lid opens once the pet has settled and shuts before it gets up.
const PrFittings = preload("pr_fittings.gd")
const Idle = preload("res://worlds/shared/idle_screen.gd")
const GLASS = preload("res://worlds/meridian/desk/idle_glass.gdshader")
const LID := 0.34
const FADE := 0.12
## Open lid, in radians past upright.
const TILT := 0.3
const WIDTH := 0.4
const DEPTH := 0.27
const THICK := 0.012
const SCREEN := Vector2(0.372, 0.20925)
# Rows from the hinge toward the pet, as [depth, key widths].
const KEYS := [
	[0.011, [1.0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1]],
	[0.017, [1.0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1.5]],
	[0.017, [1.5, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1]],
	[0.017, [1.75, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1.75]],
	[0.017, [2.25, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2.25]],
	[0.017, [1.0, 1, 1, 1.25, 5, 1.25, 1, 1, 1, 1]],
]

static var _aluminum: StandardMaterial3D
static var _pad: StandardMaterial3D
static var _black: StandardMaterial3D
static var _hinge_metal: StandardMaterial3D
static var _keyboard: ArrayMesh

var open := 0.0
var shown := 0.0
var _screen: MeshInstance3D
var _lid := Node3D.new()


## `at` is the middle of the base, `card` the viewport the idle screen draws in.
func _init(screen: MeshInstance3D, card: SubViewport, at: Vector3) -> void:
	_screen = screen
	_materials()
	var top := at + Vector3.UP * THICK / 2
	_flat(self, PrFittings.plate(Vector3(WIDTH, DEPTH, THICK), 0.018, _aluminum), at)
	_flat(self, PrFittings.plate(Vector3(0.13, 0.078, 0.0012), 0.008, _pad), top + Vector3(0, 0.0004, -0.08))
	var keys := MeshInstance3D.new()
	keys.mesh = _keys()
	keys.position = top + Vector3(0, 0, 0.098)
	add_child(keys)
	var rod := CylinderMesh.new()
	rod.top_radius = 0.0045
	rod.bottom_radius = 0.0045
	rod.height = WIDTH * 0.72
	rod.radial_segments = 12
	rod.material = _hinge_metal
	_lid.position = top + Vector3(0, 0.004, DEPTH / 2 - 0.005)
	var hinge := MeshInstance3D.new()
	hinge.mesh = rod
	hinge.rotation.z = PI / 2
	hinge.position = _lid.position
	add_child(hinge)
	add_child(_lid)
	var back := MeshInstance3D.new()
	back.mesh = PrFittings.plate(Vector3(WIDTH, 0.25, 0.007), 0.016, _aluminum)
	back.position = Vector3(0, 0.125, 0.0035)
	_lid.add_child(back)
	var bezel := MeshInstance3D.new()
	bezel.mesh = PrFittings.plate(Vector3(WIDTH - 0.01, 0.238, 0.0012), 0.012, _black)
	bezel.position = Vector3(0, 0.125, -0.0004)
	bezel.rotation.y = PI
	_lid.add_child(bezel)

	card.disable_3d = true
	card.size = Vector2i(480, 270)
	card.size_2d_override = Vector2i(1920, 1080)
	card.size_2d_override_stretch = true
	card.render_target_update_mode = SubViewport.UPDATE_ONCE
	var idle := Idle.new()
	idle.name = "Idle"
	card.add_child(idle)
	var quad := QuadMesh.new()
	quad.size = SCREEN
	var glass := ShaderMaterial.new()
	glass.shader = GLASS
	glass.set_shader_parameter("card", card.get_texture())
	screen.mesh = quad
	screen.material_override = glass
	screen.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_pose()


func advance(wanted: bool, snap: bool, delta: float) -> void:
	var before := Vector2(open, shown)
	if snap:
		open = float(wanted)
		shown = open
	elif wanted:
		if shown < 1.0:
			shown = move_toward(shown, 1, delta / FADE)
		else:
			open = move_toward(open, 1, delta / LID)
	elif open > 0.0:
		open = move_toward(open, 0, delta / LID)
	else:
		shown = move_toward(shown, 0, delta / FADE)
	if before != Vector2(open, shown):
		_pose()


## How far paws hold back from a lid on its way up or down.
func paw_guard() -> float:
	return 0.14 * (1.0 - smoothstep(0.0, 1.0, open))


func _pose() -> void:
	_lid.rotation.x = lerpf(-PI / 2, TILT, smoothstep(0, 1, open))
	_screen.transform = _lid.transform * Transform3D(Basis(Vector3.UP, PI), Vector3(0, 0.134, -0.0012))
	visible = shown > 0.0
	# The glass wakes once the lid is up. Lit on the way, the desk cues' spill
	# that rides on it sweeps the pet's face.
	_screen.visible = open > 0.9
	for part: GeometryInstance3D in find_children("*", "GeometryInstance3D", true, false) + [_screen]:
		part.transparency = 1.0 - shown


func _flat(parent: Node3D, mesh: Mesh, at: Vector3) -> void:
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.position = at
	part.rotation.x = -PI / 2
	parent.add_child(part)


static func _materials() -> void:
	if _aluminum:
		return
	_aluminum = StandardMaterial3D.new()
	_aluminum.albedo_color = Color("c9ccd1")
	_aluminum.metallic = 0.75
	_aluminum.roughness = 0.34
	_aluminum.anisotropy_enabled = true
	_aluminum.anisotropy = 0.55
	_pad = _aluminum.duplicate() as StandardMaterial3D
	_pad.albedo_color = Color("b4b8be")
	_pad.roughness = 0.2
	_black = StandardMaterial3D.new()
	_black.albedo_color = Color("0b0c0e")
	_black.roughness = 0.28
	_hinge_metal = StandardMaterial3D.new()
	_hinge_metal.albedo_color = Color("3b3e43")
	_hinge_metal.metallic = 0.7
	_hinge_metal.roughness = 0.4


static func _keys() -> ArrayMesh:
	if _keyboard:
		return _keyboard
	const SPAN := 0.34
	const GAP := 0.0028
	var tool := SurfaceTool.new()
	var z := 0.0
	for row: Array in KEYS:
		var depth: float = row[0]
		var widths: Array = row[1]
		var total: float = widths.reduce(func(sum: float, width: float) -> float: return sum + width, 0.0)
		# The pet faces away from us, so its left is +X.
		var x := SPAN / 2
		for units: float in widths:
			var width := SPAN * units / total
			var key := PrFittings.plate(Vector3(width - GAP, depth - GAP, 0.0024), 0.0022, _black)
			tool.append_from(key, 0, Transform3D(Basis(Vector3.RIGHT, -PI / 2), Vector3(x - width / 2, 0.0012, z - depth / 2)))
			x -= width
		z -= depth
	tool.set_material(_black)
	_keyboard = tool.commit()
	return _keyboard
