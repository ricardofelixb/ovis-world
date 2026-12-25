extends "res://worlds/shared/pendant.gd"

## Woven rattan lantern pendant for Selva. Replaces the linear bar diffuser
## with a warm glowing lantern core tucked cleanly inside each rattan cage.

const CORE_LIFT := 0.19


func _ready() -> void:
	super._ready()
	var core := CylinderMesh.new()
	core.top_radius = 0.092
	core.bottom_radius = 0.104
	core.height = 0.24
	core.radial_segments = 12
	core.rings = 1
	core.material = _glow
	_halo.mesh = core
	# Parent SpotLight3D is pitched -90 deg around X, so local +Z points world +Y.
	_halo.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	_halo.position = Vector3(0.0, 0.0, CORE_LIFT)
