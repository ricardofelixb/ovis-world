extends RefCounted

# Positions and targets in the desk slot's frame. Use the actual seat camera for reading.
const VIEWS := {
	"shot_desk": [Vector3(1.465, 1.71, 2.76), Vector3(0, 0.597, 0), 34.5],
	"shot_lamp_mug": [Vector3(1.46, 1.24, -0.82), Vector3(0.84, 0.966, -0.15), 35.0],
	"shot_keys": [Vector3(0.655, 1.001, -0.586), Vector3(0.56, 0.767, -0.33), 35.0],
	"shot_flag": [Vector3(-0.89, 1.23, 0.94), Vector3(-0.524, 1.036, 0.12), 39.0],
	"shot_plate": [Vector3(0.662, 0.885, 0.753), Vector3(0.52, 0.795, 0.34), 32.0],
}


static func camera_for(desk: Node3D, id: String) -> Camera3D:
	var camera := desk.get_node("focus_camera") as Camera3D
	if id == "shot_flag" or id == "shot_desk":
		(desk.get_node("flag") as Node3D).rotation.z = 0.0
	if id == "shot_guest_stool":
		return camera
	if not VIEWS.has(id):
		return null
	var view: Array = VIEWS[id]
	var eye: Vector3 = view[0]
	var target: Vector3 = view[1]
	camera.transform = Transform3D(Basis.looking_at(target - eye), eye)
	camera.fov = view[2]
	camera.near = 0.01
	return camera
