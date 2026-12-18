extends RefCounted

const Sheep = preload("res://characters/sheep/sheep_brain.gd")
var sheep := preload("res://characters/sheep/animated_sheep.tscn").instantiate() as Sheep
var clip: String
var lens: Camera3D


func _init(camera: Camera3D, name: String) -> void:
	clip = name
	lens = camera
	var desk := camera.get_parent_node_3d()
	desk.get_node("seat_mascot").add_child(sheep)
	sheep.set_process(false)
	camera.fov = 34
	var eye := Vector3(-0.1, 0.78, 1.64)
	var aim := Vector3(0, 0.41, 0.08)
	if clip == "working-typing":
		eye = Vector3(-0.14, 1.08, 1.43)
		aim = Vector3(0, 0.415, 0.16)
	elif clip == "done-celebration":
		eye = Vector3(-0.19, 0.68, 1.69)
		aim.x = 0.05
	elif clip == "idle-coffee":
		eye = Vector3(1.58, 0.81, 0.69)
	elif clip == "listening":
		eye = Vector3(-0.19, 0.63, 1.37)
		aim.y = 0.46
	camera.global_position = sheep.to_global(eye)
	camera.look_at(sheep.to_global(aim))
	if clip == "offline":
		(desk.get_node("lamp/Bulb") as SpotLight3D).light_energy = 0.12


func sample(frame: int) -> void:
	var input := sheep.input
	var time := frame / 30.0
	match clip:
		"approach-blocked":
			input.state = &"blocked"
			input.user_distance = lerpf(6, 1.9, smoothstep(0.35, 2.1, time))
			input.user_position = sheep.to_global(Vector3(0.18, 0.64, input.user_distance))
			var approach := smoothstep(0.4, 2.35, time)
			lens.global_position = sheep.to_global(Vector3(-0.37, 1.64, 2.65).lerp(Vector3(-0.1, 0.72, 1.62), approach))
			lens.look_at(sheep.to_global(Vector3(-0.4 * (1 - approach), 0.4, 0.16)))
		"working-typing":
			input.state = &"working"
			input.intensity = clampf((time - 0.5) / 3, 0, 1)
			input.cursor_row = floori(time * 5)
		"done-celebration": input.state = &"done-unseen"
		"idle-coffee": input.state = &"idle"
		"listening":
			input.state = &"listening" if frame >= 12 else &"idle"
			input.user_distance = 1.5
			input.user_position = sheep.to_global(Vector3(0.42 * cos(1.7 * time), 0.56, 1.45))
		"offline": input.state = &"offline"
	sheep.advance(1.0 / 30)
