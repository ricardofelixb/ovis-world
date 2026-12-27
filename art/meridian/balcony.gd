extends "res://worlds/shared/joinery.gd"

const District := preload("res://decor/district/district.gd")
const GLASS := preload("res://worlds/meridian/glass.tres")
const STONE := preload("res://decor/finishes/travertine.tres")
var _bronze := StandardMaterial3D.new()
var _light := StandardMaterial3D.new()
var _shade := StandardMaterial3D.new()


func build(studio: Node) -> void:
	_bronze.albedo_color = Color("443932")
	_bronze.metallic = 0.58
	_bronze.roughness = 0.38
	_light.resource_name = "lamp"
	_light.albedo_color = Color("ffdfae")
	_light.emission_enabled = true
	_light.emission = Color("ffb868")
	_light.emission_energy_multiplier = 2.8
	# One contact-shade batch, no extra shadow maps or static atlas islands.
	var falloff := GradientTexture2D.new()
	falloff.gradient = Gradient.new()
	falloff.gradient.colors = PackedColorArray([Color(0, 0, 0, 0.75), Color(0, 0, 0, 0)])
	falloff.fill = GradientTexture2D.FILL_RADIAL
	falloff.fill_from = Vector2(0.5, 0.5)
	falloff.fill_to = Vector2(1, 0.5)
	_shade.albedo_texture = falloff
	_shade.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_shade.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_wall = StaticBody3D.new()
	_wall.name = "Balcony"
	var deck := _wall
	studio.add_child(deck)
	deck.owner = studio
	_shell()
	_cafe()
	_commit()
	for hand: int in [-1, 1]:
		_batch.clear()
		_wall = StaticBody3D.new()
		_wall.name = "West" if hand < 0 else "East"
		deck.add_child(_wall)
		_slider(hand)
		_commit()
		for part: MeshInstance3D in _wall.find_children("*", "MeshInstance3D", false, false):
			if part.material_override == GLASS:
				part.name = "Pane"
	for child in deck.find_children("*", "Node", true, false):
		child.owner = studio
		if child is MeshInstance3D:
			var item := child as MeshInstance3D
			item.layers = District.DISTRICT_LAYER
			# Let Atmosphere override the emissive surface with its house circuit.
			if item.material_override == GLASS and item.get_parent() == deck:
				item.name = "Balustrade"
			if item.material_override == _light:
				item.mesh.surface_set_material(0, item.material_override)
				item.material_override = null


func _solid(at: Vector3, size: Vector3) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var collision := CollisionShape3D.new()
	collision.position = at
	collision.shape = shape
	_wall.add_child(collision)


func _shell() -> void:
	# The full slab and its shadow joint run under the flush brass door track.
	_box(_bronze, Vector3(1.5, -0.21, -9.25), Vector3(9, 0.31, 4.5))
	_solid(Vector3(1.5, -0.18, -9.25), Vector3(9, 0.36, 4.5))
	for course in 25:
		_box(WOOD, Vector3(1.5, -0.03, -7.09 - course * 0.18), Vector3(8.98, 0.06, 0.176))
	_box(BRASS, Vector3(3, 0.002, -7.04), Vector3(3, 0.004, 0.27))
	_box(_bronze, Vector3(3, 0.005, -7.12), Vector3(3, 0.003, 0.032))
	_box(_bronze, Vector3(3, 3.925, -7.09), Vector3(6, 0.21, 0.19))
	_box(BRASS, Vector3(3, 3.85, -6.99), Vector3(3, 0.016, 0.015))
	# A thin bronze fascia with a slatted soffit on the studio's beam grid.
	_box(_bronze, Vector3(1.5, 4.08, -9.31), Vector3(9.24, 0.29, 4.62))
	for slat in 38:
		_box(WOOD, Vector3(1.5, 3.919, -7.1 - slat * 0.12), Vector3(9, 0.048, 0.095))
	for x: float in [-2.9, 0, 3, 5.9]:
		_box(_bronze, Vector3(x, 3.87, -9.25), Vector3(0.12, 0.15, 4.5))
		_box(_light, Vector3(x, 3.79, -9.25), Vector3(0.035, 0.012, 4.12))
	_guards()


func _guards() -> void:
	_box(_bronze, Vector3(1.5, 0.08, -11.43), Vector3(9, 0.16, 0.14))
	_box(BRASS, Vector3(1.5, 1.073, -11.43), Vector3(9, 0.024, 0.065))
	_box(WOOD, Vector3(1.5, 1.102, -11.43), Vector3(9, 0.037, 0.075))
	_solid(Vector3(1.5, 0.56, -11.43), Vector3(9, 1.12, 0.14))
	for panel in 6:
		var x := -2.25 + 1.5 * panel
		_box(GLASS, Vector3(x, 0.61, -11.43), Vector3(1.49, 0.92, 0.018))
		for side: int in [-1, 1]:
			_box(BRASS, Vector3(x + side * 0.64, 0.18, -11.43), Vector3(0.053, 0.13, 0.045))
	for hand: int in [-1, 1]:
		var x := 1.5 + hand * 4.05
		_box(_bronze, Vector3(x + hand * 0.35, 1.9, -11.4), Vector3(0.13, 3.8, 0.13))
		_box(GLASS, Vector3(x + hand * 0.38, 0.56, -9.25), Vector3(0.02, 1.12, 4.42))
		_box(BRASS, Vector3(x + hand * 0.38, 1.12, -9.25), Vector3(0.06, 0.04, 4.42))
		_box(STONE, Vector3(x, 0.29, -9.25), Vector3(0.76, 0.55, 4.17))
		_box(BRASS, Vector3(x, 0.56, -9.25), Vector3(0.78, 0.032, 4.19))
		_box(_bronze, Vector3(x, 0.58, -9.25), Vector3(0.73, 0.02, 4.14))
		_solid(Vector3(x, 0.56, -9.25), Vector3(0.82, 1.12, 4.5))


func _cafe() -> void:
	# A bound jute mat under the group keeps the lamp off the polished boards.
	var rug := Vector3(-0.4, 0.005, -8.88)
	_box(_bronze, rug, Vector3(3.4, 0.01, 2.16))
	_box(preload("res://decor/finishes/jute_rug.tres"), rug, Vector3(3.32, 0.014, 2.08))
	var chairs: Array[Dictionary] = []
	for side: int in [-1, 1]:
		var x := -0.4 + 0.95 * side
		var yaw := 0.21 * side
		chairs.append({"x": x, "z": -8.62, "yaw": PI + yaw, "seats": 1,
			"dye": "4f796d" if side < 0 else "c6613b", "throws": ["f2d4a4"]})
		_seat(x, yaw)
		_contact(Vector3(x, 0.014, -8.62), 1.62)
		var garden := Vector3(1.5 + side * 4.05, 0.59, -9.25)
		_plant(preload("res://decor/botany/olive.tscn"), garden + Vector3.BACK * side, 0.85, side)
		_plant(preload("res://decor/botany/monstera.tscn"), garden - Vector3.BACK * side * 1.4, 0.77, 2 * side)
		_plant(preload("res://decor/botany/monstera.tscn"), garden, 0.66, -0.9 * side)
		_plant(preload("res://decor/botany/monstera.tscn"), garden + Vector3.BACK * side * 1.64, 0.48, 1.6 * side)
	preload("../furniture/upholstery.gd").new().build_mounted(_wall, chairs, WOOD, BRASS)
	_wall.get_node("Sofa").name = "GardenChairs"
	_wall.get_node("Pillows").name = "Throws"
	_table()


func _seat(x: float, yaw: float) -> void:
	var seat := Node3D.new()
	seat.name = "outdoor_seat_olive" if x < 0 else "outdoor_seat_ember"
	seat.position = Vector3(x, 0.52, -8.77)
	_wall.add_child(seat)
	var approach := Marker3D.new()
	approach.name = "Approach"
	approach.position = Vector3(0, -0.52, -1.58)
	seat.add_child(approach)
	var eye := Marker3D.new()
	eye.name = "View"
	eye.position = Vector3(0, 0.73, 0.1)
	eye.rotation = Vector3(-0.025, yaw, 0)
	seat.add_child(eye)


func _contact(at: Vector3, span: float) -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE * span
	_add(_shade, plane, at)


func _table() -> void:
	# Honed stone on a spun pedestal, with an inset brass edge and two demitasses.
	var table := Vector3(-0.4, 0, -9.31)
	_contact(table + Vector3.UP * 0.014, 1.08)
	_solid(table + Vector3.UP * 0.34, Vector3(0.82, 0.68, 0.82))
	_turn(_bronze, table + Vector3.UP * 0.025, 0.26, 0.05, 0.21)
	_turn(BRASS, table + Vector3.UP * 0.33, 0.067, 0.6, 0.046)
	_turn(BRASS, table + Vector3.UP * 0.634, 0.413, 0.016)
	_turn(STONE, table + Vector3.UP * 0.66, 0.41, 0.036)
	var glaze := StandardMaterial3D.new()
	glaze.albedo_color = Color("457777")
	glaze.roughness = 0.23
	for side: int in [-1, 1]:
		var cup := table + Vector3(side * 0.218, 0.678, side * 0.055)
		_contact(cup + Vector3.UP * 0.001, 0.23)
		_turn(glaze, cup + Vector3.UP * 0.008, 0.07, 0.016, 0.093)
		_turn(glaze, cup + Vector3.UP * 0.055, 0.036, 0.078, 0.054)
		_turn(BRASS, cup + Vector3.UP * 0.094, 0.055, 0.003)
		_turn(_bronze, cup + Vector3.UP * 0.096, 0.05, 0.002)
		_box(glaze, cup + Vector3(side * 0.08, 0.06, 0), Vector3(0.009, 0.039, 0.013))
		for edge: float in [0.04, 0.08]:
			_box(glaze, cup + Vector3(side * 0.062, edge, 0), Vector3(0.042, 0.009, 0.013))
	_lantern(table)


func _lantern(table: Vector3) -> void:
	var lamp := table + Vector3(0, 0.68, -0.18)
	_contact(lamp, 0.24)
	_turn(BRASS, lamp + Vector3.UP * 0.014, 0.081, 0.028)
	_turn(_light, lamp + Vector3.UP * 0.102, 0.072, 0.15)
	_turn(BRASS, lamp + Vector3.UP * 0.183, 0.083, 0.018, 0.07)
	_turn(BRASS, lamp + Vector3.UP * 0.203, 0.019, 0.024)
	_pool(lamp + Vector3.UP * 0.32, 2.9, 0.72)
	_pool(Vector3(3, 3.24, -9.25), 4.6, 3.8)


func _plant(scene: PackedScene, at: Vector3, size: float, yaw: float) -> void:
	var plant := scene.instantiate() as MeshInstance3D
	plant.position = at
	plant.scale = Vector3.ONE * size
	plant.rotation.y = yaw
	plant.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
	plant.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_wall.add_child(plant)


func _pool(at: Vector3, reach: float, energy: float) -> void:
	var pool := OmniLight3D.new()
	pool.position = at
	pool.light_color = Color("ffcb92")
	pool.light_energy = energy
	pool.light_specular = 0.09
	pool.light_cull_mask = District.DISTRICT_LAYER
	pool.omni_range = reach
	pool.distance_fade_enabled = true
	pool.distance_fade_begin = 10
	_wall.add_child(pool)


func _slider(hand: int) -> void:
	var center := Vector3(3 + hand * 0.75, 1.91, -7.12)
	_box(GLASS, center, Vector3(1.46, 3.79, 0.018))
	_solid(center, Vector3(1.5, 3.82, 0.054))
	for side: int in [-1, 1]:
		_box(_bronze, center + Vector3(side * 0.73, 0, 0), Vector3(0.04, 3.82, 0.054))
		_box(BRASS, center + Vector3(0, side * 1.886, 0), Vector3(1.5, 0.048, 0.057))
		var grip := center + Vector3(-hand * 0.64, -0.73, side * 0.052)
		_turn(BRASS, grip, 0.017, 0.58)
		for end: int in [-1, 1]:
			_box(BRASS, grip + Vector3(0, end * 0.23, -side * 0.026), Vector3(0.026, 0.025, 0.052))
