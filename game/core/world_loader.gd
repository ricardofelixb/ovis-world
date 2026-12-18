extends Node3D

signal world_ready(world: Node3D)
signal world_refused(world_id: StringName, missing: PackedStringArray)

const WorldContract = preload("res://core/world_contract.gd")
const SessionState = preload("res://core/session.gd")
const FADE_SECONDS := 0.3

@export var initial_world: StringName
var user := Node3D.new()
var world: Node3D
var _camera := Camera3D.new()
var _curtain := ColorRect.new()
var _pending: Node3D
var _switching := false
@onready var _session := get_node("/root/Session") as SessionState


func _ready() -> void:
	add_child(user)
	user.add_child(_camera)
	_camera.position.y = 1.65
	var layer := CanvasLayer.new()
	add_child(layer)
	layer.add_child(_curtain)
	_curtain.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_curtain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_curtain.color = Color(0, 0, 0, 0)
	_session.focus_changed.connect(_bind_desk)
	if not initial_world.is_empty():
		switch_to(initial_world)


func switch_to(world_id: StringName) -> void:
	if _switching:
		return
	var path := "res://worlds/%s/%s.tscn" % [world_id, world_id]
	if not String(world_id).is_valid_ascii_identifier() or not ResourceLoader.exists(path):
		world_refused.emit(world_id, PackedStringArray([path]))
		return
	var scene := load(path) as PackedScene
	var candidate := scene.instantiate() if scene else null
	_pending = candidate as Node3D
	var missing := WorldContract.validate(_pending) if _pending else PackedStringArray(["Node3D"])
	if not missing.is_empty():
		if candidate:
			candidate.free()
		world_refused.emit(world_id, missing)
		return

	_switching = true
	var fade := world != null and not _session.reduced_motion
	if fade:
		await _fade_to(1.0)
	if world:
		remove_child(world)
		world.queue_free()
	world = _pending
	_pending = null
	add_child(world)
	var arrival := world.find_children("arrival", "Node3D", true, false)[0] as Node3D
	user.global_transform = arrival.global_transform
	_camera.make_current()
	_bind_desk(_session.focused_agent_key)
	if fade:
		await _fade_to(0.0)
	_switching = false
	world_ready.emit(world)


func _bind_desk(agent_key: String) -> void:
	# e01 has a single Reading Room desk. Other agents stay on the board.
	if world and not agent_key.is_empty():
		var slot := world.find_children("desk_slot_?*", "Node3D", true, false)[0]
		slot.set_meta(&"agent_key", agent_key)


func _fade_to(alpha: float) -> void:
	var tween := create_tween()
	tween.tween_property(_curtain, "color:a", alpha, FADE_SECONDS)
	await tween.finished


func _exit_tree() -> void:
	if _pending:
		_pending.free()


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if not OS.is_debug_build() or not key or key.keycode != KEY_F7 or not key.pressed or key.echo:
		return
	var meridian := "res://worlds/meridian/meridian.tscn"
	var to_meridian := world and world.scene_file_path != meridian and ResourceLoader.exists(meridian)
	switch_to(&"meridian" if to_meridian else &"testbench")
