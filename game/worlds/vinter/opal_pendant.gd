extends "res://worlds/shared/pendant.gd"

## Frosted opal-glass bell pendant for Vinter. Replaces the linear bar diffuser
## with a warm glowing opal core tucked cleanly inside each glass globe shade.

const CORE_LIFT := 0.21


func _ready() -> void:
	super._ready()
	var core := SphereMesh.new()
	core.radius = 0.088
	core.height = 0.176
	core.radial_segments = 14
	core.rings = 8
	core.material = _glow
	_halo.mesh = core
	# Parent SpotLight3D is pitched -90 deg around X, so local +Z points world +Y.
	_halo.position = Vector3(0.0, 0.0, CORE_LIFT)
