extends Node3D

var units := 0
var _led := StandardMaterial3D.new()
var _pulse: Tween


func _ready() -> void:
	_led.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_led.emission_enabled = true
	_led.emission = Color("50ffc1")


func update(count: int, stale: bool, reduced: bool) -> void:
	units = count
	while get_child_count() < count:
		var index := get_child_count()
		var led := MeshInstance3D.new()
		var lens := BoxMesh.new()
		lens.size = Vector3(0.108, 0.027, 0.009)
		lens.material = _led
		led.mesh = lens
		led.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		led.position = Vector3(-0.88 + (index % 3) * 0.81, 2.36 - floori(index / 3.0) * 0.117, 0)
		add_child(led)
	for led: MeshInstance3D in get_children():
		led.visible = led.get_index() < count
	_led.albedo_color = Color("20483f") if stale else _led.emission
	if not count or stale or reduced:
		if _pulse:
			_pulse.kill()
			_pulse = null
		_led.emission_energy_multiplier = 0 if stale else 1
	elif not _pulse:
		_pulse = create_tween().set_loops()
		_pulse.tween_property(_led, "emission_energy_multiplier", 3.0, 0.25)
		_pulse.tween_property(_led, "emission_energy_multiplier", 0.1, 0.65)
