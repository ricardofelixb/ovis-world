extends Node3D

# A fixed product stage for the desk-closeups baselines, independent of floor 41's clock.
func set_time_weather(hour: float, _weather: StringName) -> void:
	var day := hour >= 6 and hour < 18
	var oak := preload("res://decor/finishes/oak.tres").duplicate() as ShaderMaterial
	oak.set_shader_parameter(&"metres", 160.0)
	oak.set_shader_parameter(&"tint", Color("acbfcc") if day else Color("7f929f"))
	($Floor as MeshInstance3D).material_override = oak
	var env := ($WorldEnvironment as WorldEnvironment).environment
	env.ambient_light_color = Color("dfeaff") if day else Color("a4bada")
	env.ambient_light_energy = 0.71 if day else 0.29
	var key := $Key as SpotLight3D
	key.light_color = Color("f6f8ff") if day else Color("ffcd98")
	key.light_energy = 6.2 if day else 3.2
	key.look_at(Vector3(0, 0.58, 0))
	($Rim as SpotLight3D).look_at(Vector3(0.1, 0.66, 0))
	var fill := $Fill as SpotLight3D
	fill.look_at(Vector3(0, 0.48, 0))
	fill.light_energy = 2.4 if day else 1.1
