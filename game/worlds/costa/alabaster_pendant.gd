extends "res://worlds/shared/pendant.gd"

## Frosted alabaster globe pendant for Costa. Replaces the linear bar diffuser
## with a warm glowing spherical core nested dead-center inside each alabaster globe.

const CORE_LIFT := 0.185


func _ready() -> void:
	super._ready()
	var core := SphereMesh.new()
	core.radius = 0.095
	core.height = 0.190
	core.radial_segments = 14
	core.rings = 8
	core.material = _glow
	_halo.mesh = core
	# Parent SpotLight3D is pitched -90 deg around X, so local +Z points world +Y.
	_halo.position = Vector3(0.0, 0.0, CORE_LIFT)
