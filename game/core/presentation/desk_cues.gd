extends RefCounted

const Cast = preload("res://characters/cast/cast.gd")
const Board = preload("operations_board.gd")
const SHEEP := "res://characters/sheep/animated_sheep.tscn"

var pose: StringName
var raised := false
var finished := false
var steam := false
var intensity := 0.0
var actor: Node3D
var _input: Resource
var _desk: Node3D
var _pulse: Tween
var _vapour: CPUParticles3D
var _spill: OmniLight3D
var _species: StringName
var _last := {}
var _animate := false
var _burst := 0.0
var _remaining := 0.0
var _celebrated := {}


func mount(desk: Node3D) -> void:
	_desk = desk
	_vapour = CPUParticles3D.new()
	_spill = OmniLight3D.new()
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(1, 0.95, 0.9, 0.13)
	var mist := SphereMesh.new()
	mist.radius = 0.012
	mist.height = 0.035
	mist.material = mat
	_vapour.mesh = mist
	_vapour.layers = 2
	_vapour.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_vapour.position.y = 0.11
	_vapour.gravity = Vector3(0.04, 0.3, 0)
	_vapour.emitting = false
	desk.get_node("mug").add_child(_vapour)
	_spill.position.z = 0.14
	_spill.omni_range = 0.95
	_spill.visible = false
	desk.get_node("monitor_surface").add_child(_spill)


func apply(agent: Dictionary, stale: bool, reduced: bool) -> void:
	var status := str(agent.get("attention", "unknown"))
	var inactive: bool = stale or agent.get("freshness", "live") != "live"
	var was_raised := raised
	var was_finished := finished
	raised = not inactive and (agent.get("needsYou", false) or agent.get("pendingPrompt", false))
	finished = not inactive and not raised and not Board._helper(agent) \
		and status == "done" and not agent.get("finishSeen", false)
	steam = not inactive and not raised and status == "working"
	if inactive or raised:
		pose = &"unknown" if inactive else &"blocked"
	elif status == "done":
		pose = _finish_pose(agent)
	else:
		pose = StringName(status)
	var replaced: bool = agent.get("key") != _last.get("key")
	_animate = steam and not reduced
	if not _animate or replaced:
		_burst = 0.0
		_remaining = 0.0
	if not steam or replaced:
		output(0, Color.BLACK)
	_last = agent
	if not _desk:
		return
	_vapour.visible = steam
	_vapour.emitting = steam and not reduced
	# The brass arm rests horizontally about the authored pivot.
	var flag := _desk.get_node("flag") as Node3D
	var up := raised or finished
	flag.set_meta(&"raised", up)
	flag.rotation_degrees.z = 0.0 if up else -96.0
	var bulb := _desk.get_node("lamp/Bulb") as SpotLight3D
	bulb.light_color = Color("ff9c37") if raised else Color("89e6c4") if finished else Color("ffdeb9")
	var hold_raised := raised and was_raised
	var hold_finished := finished and was_finished
	if (not hold_raised and not hold_finished) or reduced:
		if _pulse:
			_pulse.kill()
		bulb.light_energy = 0.3 if inactive else 4.5 if raised else 3.8 if finished else 1.4
		if (raised or finished) and not reduced:
			_pulse = bulb.create_tween()
			_pulse.tween_property(bulb, "light_energy", 7.0 if raised else 5.4, 0.18)
			_pulse.tween_property(bulb, "light_energy", 4.5 if raised else 3.8, 0.45)
	_mascot(agent, inactive, reduced)
	_pose_hands()


# Keep the DONE inscription on reconnect, but don't restart a one-shot action.
func _finish_pose(agent: Dictionary) -> StringName:
	if not agent.get("finish"):
		return &"done-unseen"
	var finish: Dictionary = agent.finish
	var key := str(agent.key)
	if _celebrated.get(key) == finish:
		return pose if _last.get("key") == key and pose == &"done-unseen" else &"idle"
	_celebrated[key] = finish.duplicate()
	return &"done-unseen"


func _mascot(agent: Dictionary, inactive: bool, reduced: bool) -> void:
	if agent.is_empty():
		if actor:
			actor.free()
		actor = null
		_input = null
		_species = &""
		return
	var species := StringName(str(agent.get("species", "sheep")))
	if species not in Cast.EYE_DEPTH:
		species = &"sheep"
	if _species != species:
		_species = species
		if actor:
			actor.free()
		_input = null
		var path := SHEEP if species == &"sheep" else "res://characters/cast/cast.tscn"
		if not ResourceLoader.exists(path):
			return
		actor = (load(path) as PackedScene).instantiate() as Node3D
		if actor is Cast:
			(actor as Cast).set_species(species)
		else:
			_input = actor.get("input")
		_desk.get_node("seat_mascot").add_child(actor)
	if actor is Cast:
		(actor as Cast).set_reduced_motion(reduced or inactive)
		var mood := StringName(str(agent.get("mood", "content")))
		if inactive or pose == &"idle":
			mood = &"content"
		elif steam:
			mood = &"stab"
		(actor as Cast).set_mood(mood)
	elif _input:
		_input.set("state", pose)
	if actor and actor.get_meta(&"dim", false) != inactive:
		actor.set_meta(&"dim", inactive)
		for mesh: MeshInstance3D in actor.find_children("*", "MeshInstance3D", true, false):
			mesh.transparency = 0.45 if inactive else 0.0


func gaze(eye: Vector3, distance: float) -> void:
	if actor is Cast:
		(actor as Cast).set_attention(actor.to_local(eye))
	elif _input:
		_input.set("user_position", eye)
		_input.set("user_distance", distance)


func output(value: float, color: Color) -> void:
	intensity = value
	if _desk:
		_spill.visible = value > 0
		_spill.light_color = color
		_pose_hands()


# Local acting only. Neither a watch nor output is needed to read and type.
func advance(delta: float) -> void:
	if not _animate:
		return
	_remaining -= delta
	if _remaining <= 0:
		_pose_hands()


func _pose_hands() -> void:
	if _animate and _remaining <= 0:
		if _burst > 0:
			_burst = 0.0
			_remaining = randf_range(.65, 1.85)
		else:
			_burst = randf_range(.38, .88)
			_remaining = randf_range(1.3, 3.6)
	var drive := intensity if intensity > 0 and _animate else _burst
	if actor is Cast:
		(actor as Cast).set_typing(drive)
	elif _input:
		_input.set("intensity", drive)
