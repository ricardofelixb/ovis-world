extends "res://tests/case.gd"

const Desktop = preload("res://core/interaction/desktop.gd")
const Loader = preload("res://core/world_loader.gd")
const Card = preload("res://core/settings/graphics_card.gd")
const SessionState = preload("res://core/session.gd")
const Peer = preload("res://tests/interaction/speech-interrupt.gd").Peer

var controls: Desktop


func _navigation_map() -> RID:
	var walk := controls.walk
	# As in test_layout, flush only an isolated map for the synchronous runner.
	var map := NavigationServer3D.map_create()
	NavigationServer3D.map_set_use_async_iterations(map, false)
	NavigationServer3D.region_set_use_async_iterations(walk.get_rid(), false)
	walk.set_navigation_map(map)
	NavigationServer3D.map_force_update(map)
	return map


func _check_jump(key: String) -> void:
	var walk := controls.walk
	var target := controls._people[key]
	check(walk.standing and not walk.seated and walk.body.global_position.is_equal_approx(target.approach),
		"standing in front of " + key)
	check((-walk.eye.global_basis.z).is_equal_approx(walk.eye.global_position.direction_to(target.bounds.get_center()))
		and controls._action_target() == target, "reticle aims at " + key)
	check(not controls._fade.visible and controls._roaming() and not controls.pointer.current
		and not controls._goal and not controls._aim, "free to look and move after the jump")
