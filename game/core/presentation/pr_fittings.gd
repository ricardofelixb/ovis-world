extends "res://worlds/shared/joinery.gd"

## Batch the fixed cabinet hardware by finish. Only the plates, lamps and
## keys need to move. Keep the feet and tray inside the old footprint.
const FELT := preload("res://decor/finishes/felt.tres")
var _bronze := BRASS.duplicate() as StandardMaterial3D
var _ebony := StandardMaterial3D.new()


func build(body: StaticBody3D, size: Vector2, center: float, depth: float, top: float, pitch: Vector2) -> void:
	_wall = body
	_bronze.metallic = 0.48
	_ebony.albedo_color = Color("131916")
	_ebony.roughness = 0.61
	var height := size.y
	var foot := center - height / 2
	_box(WOOD, Vector3(0, center, -0.014), Vector3(size.x, height, depth + 0.014))
	_box(FELT, Vector3(0, center, 0.021), Vector3(size.x - 0.08, height - 0.08, 0.008))
	_box(WOOD, Vector3(0, center, 0.021), Vector3(0.018, height - 0.08, 0.032))
	for side: int in [-1, 1]:
		_frame(side, size, center, foot)
		for i in 4:
			var y := center + top - pitch.y * i
			# Recessed pockets and the brass spindle ends.
			_box(_ebony, Vector3(side * pitch.x / 2, y - 0.004, 0.026), Vector3(0.944, 0.224, 0.004))
			for end: int in [-1, 1]:
				_box(_bronze, Vector3(side * pitch.x / 2 + end * 0.471, y, 0.036), Vector3(0.012, 0.043, 0.024))
	_crown(center + height / 2)
	_tray(foot)
	_commit()
	for part: MeshInstance3D in body.find_children("*", "MeshInstance3D", false, false):
		if part.material_override == WOOD:
			part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


func _frame(side: int, size: Vector2, center: float, foot: float) -> void:
	var x := side * (size.x / 2 - 0.035)
	_box(WOOD, Vector3(x, center, 0.025), Vector3(0.07, size.y, 0.072))
	_box(_bronze, Vector3(x - side * 0.031, center, 0.062), Vector3(0.007, size.y, 0.007))
	for groove in 3:
		_box(_ebony, Vector3(x + side * (groove - 1) * 0.011, center, 0.061), Vector3(0.004, size.y - 0.1, 0.002))
	for y: float in [foot + 0.026, foot + size.y - 0.026]:
		_box(_bronze, Vector3(x, y, 0.062), Vector3(0.065, 0.04, 0.008))
	x = side * 0.82
	_box(WOOD, Vector3(x, foot / 2, 0), Vector3(0.065, foot, 0.06))
	_box(_bronze, Vector3(x, foot / 2, 0.03), Vector3(0.009, foot, 0.004))
	for y: float in [0.055, foot - 0.038]:
		_box(_bronze, Vector3(x, y, 0), Vector3(0.074, 0.066, 0.074))
	_box(WOOD, Vector3(x, 0.02, 0), Vector3(0.094, 0.034, 0.36))
	_box(_bronze, Vector3(x, 0.003, 0), Vector3(0.098, 0.006, 0.364))


func _crown(y: float) -> void:
	var lamp := StandardMaterial3D.new()
	lamp.albedo_color = Color("ffe3aa")
	lamp.emission_enabled = true
	lamp.emission = Color("ffbc62")
	lamp.emission_energy_multiplier = 1.7
	_box(WOOD, Vector3(0, y - 0.095, 0.035), Vector3(1.94, 0.185, 0.044))
	_box(_bronze, Vector3(0, y - 0.106, 0.059), Vector3(1.17, 0.112, 0.009))
	_box(_ebony, Vector3(0, y - 0.106, 0.064), Vector3(1.156, 0.098, 0.004))
	for side: int in [-1, 1]:
		for i in 3:
			_box(_bronze, Vector3(0.77 * side, y - 0.106 + (i - 1) * 0.016, 0.059), Vector3(0.29 - absf(i - 1) * 0.083, 0.004, 0.006))
	_box(_bronze, Vector3(0, y - 0.183, 0.056), Vector3(1.92, 0.007, 0.012))
	_box(WOOD, Vector3(0, y - 0.012, 0.065), Vector3(2.055, 0.032, 0.108))
	_box(_bronze, Vector3(0, y - 0.022, 0.12), Vector3(2.03, 0.006, 0.005))
	_box(lamp, Vector3(0, y - 0.031, 0.108), Vector3(1.86, 0.005, 0.012))


func _tray(y: float) -> void:
	_box(WOOD, Vector3(0, y + 0.09, 0.036), Vector3(1.94, 0.179, 0.044))
	_box(_bronze, Vector3(0, y + 0.176, 0.058), Vector3(1.92, 0.006, 0.008))
	_box(WOOD, Vector3(0, y, 0.075), Vector3(2.048, 0.036, 0.183))
	_box(_ebony, Vector3(0, y + 0.018, 0.106), Vector3(1.975, 0.005, 0.1))
	_box(WOOD, Vector3(0, y + 0.037, 0.159), Vector3(2.048, 0.05, 0.02))
	_box(_bronze, Vector3(0, y + 0.062, 0.159), Vector3(2.048, 0.006, 0.022))
	for side: int in [-1, 1]:
		_box(WOOD, Vector3(side * 1.001, y + 0.032, 0.11), Vector3(0.04, 0.06, 0.1))


## Rounded rectangle with a polished bevel. Shared by all identical plates.
static func plate(size: Vector3, radius: float, finish: Material) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	tool.set_material(finish)
	var half := size / 2
	var core := Vector2(half.x, half.y) - Vector2.ONE * radius
	var bevel := minf(0.005, half.z * 0.7)
	const STEPS := 6
	const RING := 4 * STEPS
	for layer in 3:
		for i in RING:
			var corner := floori(float(i) / STEPS)
			var center := core * Vector2.from_angle((corner + 0.5) * PI / 2).sign()
			var outward := Vector2.from_angle((corner + float(i % STEPS) / (STEPS - 1)) * PI / 2)
			var point := center + outward * (radius - bevel if layer == 0 else radius)
			var z := half.z if layer == 0 else (half.z - bevel if layer == 1 else -half.z)
			var normal := Vector3(outward.x, outward.y, 0.5 if layer == 1 else 0.0)
			tool.set_normal(Vector3.BACK if layer == 0 else normal.normalized())
			tool.set_uv(Vector2(0.5 + point.x / size.x, 0.5 - point.y / size.y))
			tool.add_vertex(Vector3(point.x, point.y, z))
			var a := layer * RING + i
			var b := layer * RING + (i + 1) % RING
			if layer < 2:
				for index: int in [a, b, a + RING, b, b + RING, a + RING]:
					tool.add_index(index)
	for i in range(1, RING - 1):
		for index: int in [0, i + 1, i, RING * 2, RING * 2 + i, RING * 2 + i + 1]:
			tool.add_index(index)
	tool.generate_tangents()
	return tool.commit()
