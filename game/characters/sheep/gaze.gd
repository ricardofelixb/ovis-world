extends RefCounted

const State = preload("mascot_state.gd")
const FORWARD := Vector3(0, 0.507, 2)
var eyes: Marker3D
var head := Marker3D.new()
var screen: Node3D
var trail: Array[Vector4] = []
var clock := 0.0
var look := LookAtModifier3D.new()


func _init(body: Node3D, rig: Skeleton3D) -> void:
	eyes = body.get_node("Gaze")
	screen = body.get_node_or_null("../../monitor_surface")
	body.add_child(head)
	head.position = FORWARD
	rig.add_child(look)
	rig.move_child(look, 0)
	look.bone_name = "DEF-head"
	look.forward_axis = SkeletonModifier3D.BONE_AXIS_PLUS_Z
	look.target_node = look.get_path_to(head)
	for modifier: LookAtModifier3D in [look, rig.get_node("LookL"), rig.get_node("LookR")]:
		modifier.use_angle_limitation = true
		modifier.primary_limit_angle = deg_to_rad(48 if modifier == look else 27)
		modifier.secondary_limit_angle = deg_to_rad(18)


func advance(input: State, pose: StringName, delta: float) -> void:
	if pose == &"still":
		trail.clear()
		eyes.position = FORWARD
		head.position = FORWARD
		look.influence = 0
		return
	var target := FORWARD
	var tracking := input.user_distance <= 2.5 or input.speaking_envelope > 0
	if tracking:
		target = eyes.get_parent_node_3d().to_local(input.user_position)
	elif input.state == &"working" and screen:
		var row := 0.16 - clampi(input.cursor_row, 0, 23) * 0.014
		target = eyes.get_parent_node_3d().to_local(screen.to_global(Vector3(0, row, 0)))
	elif pose == &"glance":
		target = Vector3(2, 0.95, 2)
	elif input.state == &"blocked":
		target = Vector3(-0.56, 0.55, 1.28)
	eyes.position = eyes.position.lerp(target, 1 - exp(-60 * delta))
	if delta <= 0:
		return
	clock += delta
	trail.append(Vector4(target.x, target.y, target.z, clock))
	while trail.size() > 1 and trail[1].w <= clock - 0.1199:
		trail.pop_front()
	var delayed := trail[0]
	if delayed.w <= clock - 0.1199:
		head.position = head.position.lerp(Vector3(delayed.x, delayed.y, delayed.z), 1 - exp(-15 * delta))
		look.influence = 0.72
