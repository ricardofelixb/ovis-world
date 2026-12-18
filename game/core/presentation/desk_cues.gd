extends RefCounted

const Cast = preload("res://characters/cast/cast.gd")
const SHEEP := "res://characters/sheep/animated_sheep.tscn"

var pose: StringName
var raised := false
var steam := false
var intensity := 0.0
var actor: Node3D
var _input: Resource
var _desk: Node3D
var _pulse: Tween
var _vapour: CPUParticles3D
var _spill: OmniLight3D
var _card: Label
var _species: StringName
var _last := {}
var _celebrated := {}


func mount(desk: Node3D) -> void:
	_desk = desk
	_vapour = CPUParticles3D.new()
	_spill = OmniLight3D.new()
	_card = Label.new()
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
	_card.position = Vector2(96, 965)
	_card.add_theme_font_size_override("font_size", 46)
	_card.add_theme_color_override("font_color", Color("ffedcc"))
	var paper := StyleBoxFlat.new()
	paper.bg_color = Color("102328")
	_card.add_theme_stylebox_override("normal", paper)
	desk.get_node("Terminal/Idle").add_child(_card)


func apply(agent: Dictionary, stale: bool, reduced: bool) -> void:
	var status := str(agent.get("attention", "unknown"))
	var inactive: bool = stale or agent.get("freshness", "live") != "live"
	var was_raised := raised
	raised = not inactive and agent.get("needsYou", false)
	steam = not inactive and status == "working"
	if inactive or raised:
		pose = &"unknown" if inactive else &"blocked"
	elif status == "done":
		pose = _finish_pose(agent)
	else:
		pose = StringName(status)
	if not steam or agent.get("key") != _last.get("key"):
		output(0, Color.BLACK)
	_last = agent
	if not _desk:
		return
	var label := str(agent.get("label", "Reading Room")).strip_escapes().strip_edges().left(14)
	var word := "RECONNECTING" if stale else "AWAY" if inactive else "NEED YOU" if raised else status.to_upper()
	var card := "%s   /   %s" % [label, word]
	if _card.text != card:
		_card.text = card
		(_desk.get_node("Terminal") as SubViewport).render_target_update_mode = SubViewport.UPDATE_ONCE
	var inscription := _desk.get_node("nameplate/Inscription") as Label3D
	var detail := _desk.get_node("nameplate/Status") as Label3D
	inscription.text = label
	detail.text = ("●  " if not inactive and not agent.is_empty() else "○  ") + word
	inscription.modulate.a = 0.45 if inactive else 1.0
	detail.modulate.a = inscription.modulate.a
	_vapour.visible = steam
	_vapour.emitting = steam and not reduced
	# The brass arm rests horizontally about the authored pivot.
	(_desk.get_node("flag") as Node3D).rotation_degrees.z = 0.0 if raised else -96.0
	var bulb := _desk.get_node("lamp/Bulb") as SpotLight3D
	bulb.light_color = Color("ff9c37") if raised else Color("ffdeb9")
	if not raised or not was_raised or reduced:
		if _pulse:
			_pulse.kill()
		bulb.light_energy = 0.3 if inactive else 4.5 if raised else 1.4
		if raised and not reduced:
			_pulse = bulb.create_tween()
			_pulse.tween_property(bulb, "light_energy", 7.0, 0.18)
			_pulse.tween_property(bulb, "light_energy", 4.5, 0.45)
	_mascot(agent, inactive, reduced)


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
		var resting := inactive or pose == &"idle"
		(actor as Cast).set_mood(&"content" if resting else StringName(str(agent.get("mood", "content"))))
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
		if actor is Cast:
			(actor as Cast).set_typing(value)
		elif _input:
			_input.set("intensity", value)
