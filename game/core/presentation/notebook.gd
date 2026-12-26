extends Node3D

## A leather journal in a walnut cradle. The lounge edition lies on the coffee table.
const Joinery = preload("res://worlds/shared/joinery.gd")
const Ui = preload("res://core/ui/theme.gd")
const GOLD = Joinery.BRASS
const WOOD = Joinery.WOOD
const SHARED := Vector3(-15.31, 0.390, -0.05)
const MERIDIAN := Vector3(-14.79, 0.415, 0.25)
var book := StaticBody3D.new()
var shared_edition := false
var _front := StaticBody3D.new()


func _init(shared: bool) -> void:
	shared_edition = shared
	add_child(book)
	var pieces := Joinery.new()
	pieces._wall = book
	var paper := StandardMaterial3D.new()
	paper.albedo_color = Color("eedab0")
	paper.roughness = 0.85
	var leather := ShaderMaterial.new()
	leather.shader = preload("journal.gdshader")
	leather.set_shader_parameter("dye", Color("7c2917") if shared else Color("196961"))
	leather.set_shader_parameter("grain", preload("res://decor/finishes/felt_normal.res"))
	leather.set_shader_parameter("mottle", preload("res://decor/finishes/bark_color.res"))
	# Individual signatures show along the fore edge, under the cover overhang.
	for i in 7:
		pieces._box(paper, Vector3(0, 0, -0.012 + i * 0.004), Vector3(0.206 - (i % 3) * 0.0006, 0.278, 0.0039))
	pieces._box(leather, Vector3(0, 0, -0.016), Vector3(0.216, 0.288, 0.005))
	pieces._turn(leather, Vector3(-0.107, 0, 0), 0.019, 0.288)
	for y: float in [-0.115, -0.104, 0.104, 0.115]:
		pieces._turn(GOLD, Vector3(-0.107, y, 0), 0.0195, 0.003)
	pieces._box(GOLD, Vector3(0.045, -0.152, 0), Vector3(0.011, 0.031, 0.001))
	_pen(pieces, leather)
	pieces._commit()
	var hinge := Node3D.new()
	hinge.name = "Hinge"
	book.add_child(hinge)
	hinge.position = Vector3(-0.107, 0, 0.016)
	hinge.add_child(_front)
	_front.position = -hinge.position
	pieces = Joinery.new()
	pieces._wall = _front
	pieces._box(leather, Vector3(0, 0, 0.016), Vector3(0.216, 0.288, 0.005))
	for side: int in [-1, 1]:
		pieces._box(GOLD, Vector3(0, side * 0.131, 0.0186), Vector3(0.186, 0.0016, 0.0005))
		pieces._box(GOLD, Vector3(side * 0.093, 0, 0.0186), Vector3(0.0016, 0.263, 0.0005))
		for corner: int in [-1, 1]:
			pieces._box(GOLD, Vector3(side * 0.089, corner * 0.127, 0.0187), Vector3(0.006, 0.006, 0.0006))
	pieces._box(GOLD, Vector3(0, -0.004, 0.0187), Vector3(0.051, 0.0015, 0.0006))
	_sunrise(pieces)
	pieces._commit()
	_stamp("N O T E S", 0.018, 0.027)
	_stamp("GENERAL" if shared else "WORKSPACE", -0.026, 0.014)
	if shared:
		book.rotation = Vector3(-PI / 2, -0.14, 0)
		book.position.y = 0.0195
		_contact(Vector3.ZERO, Vector2(0.29, 0.35), false)
	else:
		book.rotation.x = -0.32
		book.position.y = 1.2
		_stand()


func _pen(pieces: Joinery, leather: ShaderMaterial) -> void:
	# Lacquer barrel, cap, clip and brass bands.
	var ink := StandardMaterial3D.new()
	ink.albedo_color = Color("151c1b")
	ink.roughness = 0.19
	pieces._turn(ink, Vector3(0.123, 0, 0), 0.008, 0.18)
	pieces._turn(ink, Vector3(0.123, 0.069, 0), 0.009, 0.066)
	for y: float in [-0.089, 0.036, 0.042, 0.101]:
		pieces._turn(GOLD, Vector3(0.123, y, 0), 0.0094, 0.003)
	pieces._box(GOLD, Vector3(0.123, 0.077, 0.01), Vector3(0.004, 0.048, 0.003))
	pieces._box(leather, Vector3(0.113, 0, 0), Vector3(0.042, 0.028, 0.022))


func _sunrise(pieces: Joinery) -> void:
	# A rising sun over water, stamped into the binding.
	for i in 17:
		var angle := PI * i / 16.0
		var center := Vector3(cos(angle), sin(angle), 0) * 0.029 + Vector3(0, 0.062, 0.0189)
		var ray := BoxMesh.new()
		ray.size = Vector3(0.0013, 0.011 if i % 2 == 0 else 0.006, 0.0005)
		pieces._batch[GOLD].append_from(ray, 0, Transform3D(Basis(Vector3.BACK, angle - PI / 2), center))
	for i in 5:
		pieces._box(GOLD, Vector3(0, 0.061 - i * 0.003, 0.0189), Vector3(0.041 - i * 0.006, 0.0013, 0.0005))


func _stamp(words: String, y: float, height: float) -> void:
	var label := Label3D.new()
	label.text = words
	label.font_size = 72
	label.pixel_size = height / label.font_size
	label.outline_size = 0
	label.modulate = Ui.BRASS
	label.position = Vector3(0, y, 0.0192)
	label.visibility_range_end = 6
	_front.add_child(label)


func _stand() -> void:
	var parts := Joinery.new()
	var turned := WOOD.duplicate() as StandardMaterial3D
	parts._wall = StaticBody3D.new()
	add_child(parts._wall)
	parts._turn(turned, Vector3(0, 0.014, 0), 0.134, 0.028, 0.127)
	parts._turn(GOLD, Vector3(0, 0.031, 0), 0.124, 0.006)
	parts._turn(turned, Vector3(0, 0.54, 0), 0.035, 1.016, 0.024)
	for y: float in [0.05, 1.024]:
		parts._turn(GOLD, Vector3(0, y, 0), 0.039, 0.035)
	parts._box(WOOD, Vector3(0, 1.04, 0.025), Vector3(0.295, 0.028, 0.16))
	parts._box(GOLD, Vector3(0, 1.056, 0.089), Vector3(0.295, 0.022, 0.01))
	parts._box(WOOD, Vector3(0, 1.14, -0.071), Vector3(0.12, 0.18, 0.024))
	parts._commit()


func lamp(offset: Vector3) -> void:
	var parts := Joinery.new()
	var turned := WOOD.duplicate() as StandardMaterial3D
	parts._wall = StaticBody3D.new()
	add_child(parts._wall)
	parts._wall.position = offset
	_contact(offset, Vector2(0.24, 0.24), true)
	parts._turn(turned, Vector3(0, 0.012, 0), 0.084, 0.024, 0.08)
	parts._turn(GOLD, Vector3(0, 0.026, 0), 0.08, 0.005)
	parts._turn(GOLD, Vector3(0, 0.134, 0), 0.009, 0.216)
	parts._turn(GOLD, Vector3(0, 0.202, 0), 0.028, 0.035, 0.04)
	var opal := StandardMaterial3D.new()
	opal.emission_enabled = true
	opal.emission = Color("ffcf83")
	opal.emission_energy_multiplier = 1.2
	parts._turn(opal, Vector3(0, 0.266, 0), 0.13, 0.105, 0.078)
	parts._turn(GOLD, Vector3(0, 0.216, 0), 0.131, 0.006)
	parts._turn(GOLD, Vector3(0, 0.32, 0), 0.08, 0.007, 0.072)
	parts._turn(GOLD, Vector3(0, 0.329, 0), 0.012, 0.015)
	parts._commit()
	var glow := OmniLight3D.new()
	parts._wall.add_child(glow)
	glow.position.y = 0.21
	glow.light_color = Color("ffd9a1")
	glow.light_energy = 0.22
	glow.omni_range = 1.2
	glow.light_bake_mode = Light3D.BAKE_DISABLED
	glow.light_volumetric_fog_energy = 0
	glow.distance_fade_enabled = true
	glow.distance_fade_begin = 8
	glow.distance_fade_length = 3


# The baked tabletop predates the journal and lamp.
func _contact(at: Vector3, size: Vector2, round_base: bool) -> void:
	var shadow := Decal.new()
	var falloff := GradientTexture2D.new()
	falloff.fill = GradientTexture2D.FILL_RADIAL if round_base else GradientTexture2D.FILL_SQUARE
	falloff.fill_from = Vector2(0.5, 0.5)
	falloff.fill_to = Vector2(1, 0.5)
	falloff.gradient = Gradient.new()
	falloff.gradient.colors = PackedColorArray([Color(0, 0, 0, 0.85), Color(0, 0, 0, 0)])
	falloff.gradient.offsets = PackedFloat32Array([0.62, 1.0])
	shadow.texture_albedo = falloff
	shadow.size = Vector3(size.x, 0.008, size.y)
	shadow.position = at
	shadow.rotation.y = 0.0 if round_base else book.rotation.y
	add_child(shadow)
