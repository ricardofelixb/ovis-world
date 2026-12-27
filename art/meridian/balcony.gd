extends "res://worlds/shared/joinery.gd"

const District := preload("res://decor/district/district.gd")
const GLASS := preload("res://worlds/meridian/glass.tres")
const STONE := preload("res://decor/finishes/travertine.tres")
var _bronze := StandardMaterial3D.new()
var _light := StandardMaterial3D.new()


func build(studio: Node) -> void:
	_bronze.albedo_color = Color("443932")
	_bronze.metallic = 0.58
	_bronze.roughness = 0.38
	_light.resource_name = "lamp"
	_light.albedo_color = Color("ffdfae")
	_light.emission_enabled = true
	_light.emission = Color("ffb868")
	_light.emission_energy_multiplier = 2.8
	_wall = StaticBody3D.new()
	_wall.name = "Balcony"
	var deck := _wall
	studio.add_child(deck)
	deck.owner = studio
	_shell()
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
			if item.material_override:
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
	_box(BRASS, Vector3(3, 0.002, -7.01), Vector3(3, 0.004, 0.2))
	_box(_bronze, Vector3(3, 0.005, -7.064), Vector3(3, 0.003, 0.032))
	# A thin bronze fascia with a slatted soffit on the studio's beam grid.
	_box(_bronze, Vector3(1.5, 4.08, -9.31), Vector3(9.24, 0.29, 4.62))
	for slat in 38:
		_box(WOOD, Vector3(1.5, 3.919, -7.1 - slat * 0.12), Vector3(9, 0.048, 0.095))
	for x: float in [-2.9, 0, 3, 5.9]:
		_box(_bronze, Vector3(x, 3.87, -9.25), Vector3(0.12, 0.15, 4.5))
		_box(_light, Vector3(x, 3.79, -9.25), Vector3(0.035, 0.012, 4.12))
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


func _slider(hand: int) -> void:
	var center := Vector3(3 + hand * 0.75, 1.91, -7.08)
	_box(GLASS, center, Vector3(1.46, 3.79, 0.018))
	_solid(center, Vector3(1.5, 3.82, 0.054))
	for side: int in [-1, 1]:
		_box(_bronze, center + Vector3(side * 0.73, 0, 0), Vector3(0.04, 3.82, 0.054))
		_box(BRASS, center + Vector3(0, side * 1.886, 0), Vector3(1.5, 0.048, 0.057))
		var grip := center + Vector3(-hand * 0.64, -0.73, side * 0.071)
		_turn(BRASS, grip, 0.017, 0.58)
		for end: int in [-1, 1]:
			_box(BRASS, grip + Vector3(0, end * 0.23, -side * 0.035), Vector3(0.026, 0.025, 0.07))
