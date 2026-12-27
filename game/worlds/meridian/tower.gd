extends "res://decor/district/district.gd"


# Fill the previously unseen central lot in the existing district batches.
# The tower meets the studio slab at level 41, with a setback above the roof.
func _blocks() -> void:
	super._blocks()
	_part(Vector3(0, -2, 0), Vector3(108, 4, 108), METAL)
	_part(Vector3(0, 8, 0), Vector3(82, 16, 76), FACADE, 0.35)
	_part(Vector3(-6, 79.9, 0), Vector3(48, 159.8, 14), FACADE, 0.74)
	_part(Vector3(-6, 164.43, 0), Vector3(48, 0.42, 14.2), METAL)
	_part(Vector3(-6, 170, 0), Vector3(44, 11, 13), FACADE, 0.74)
	for floor_index in range(5, 41):
		_part(Vector3(-6, 3.9 * floor_index, -7.06), Vector3(48, 0.24, 0.22), METAL)
	for i in 17:
		_part(Vector3(i * 3 - 30, 88, -7.1), Vector3(0.15, 143.6, 0.24), METAL)
