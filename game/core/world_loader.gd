extends Node3D

signal world_ready(world: Node3D)
signal world_refused(world_id: StringName, missing: PackedStringArray)

const WorldContract = preload("res://core/world_contract.gd")
const SessionState = preload("res://core/session.gd")
const DeskBinder = preload("res://core/presentation/desk_binder.gd")
const FADE_SECONDS := 0.3

@export var initial_world: StringName
var user := Node3D.new()
var world: Node3D
var binder: DeskBinder
var _camera := Camera3D.new()
var _curtain := ColorRect.new()
var _pending: Node3D
var _switching := false
var _last_world: StringName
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
	if not initial_world.is_empty():
		switch_to(initial_world)


func switch_to(world_id: StringName) -> void:
	if _switching:
		return
	var next := _load_validated(world_id)
	if not next:
		return
	_pending = next
	_switching = true
	var fade := world != null and not _session.reduced_motion
	if fade:
		await _fade_to(1.0)
	_swap_world()
	if fade:
		await _fade_to(0.0)
	_switching = false
	world_ready.emit(world)


func _load_validated(world_id: StringName) -> Node3D:
	var path := "res://worlds/%s/%s.tscn" % [world_id, world_id]
	if not String(world_id).is_valid_ascii_identifier() or not ResourceLoader.exists(path):
		world_refused.emit(world_id, PackedStringArray([path]))
		return null
	var scene := load(path) as PackedScene
	var candidate := scene.instantiate() if scene else null
	var next := candidate as Node3D
	var missing := WorldContract.validate(next) if next else PackedStringArray(["Node3D"])
	if not missing.is_empty():
		if candidate:
			candidate.free()
		world_refused.emit(world_id, missing)
		return null
	if world_id != &"testbench":
		_last_world = world_id
	if next.has_method(&"mount_default_desk"):
		next.call(&"mount_default_desk")
	return next


func _swap_world() -> void:
	if world:
		remove_child(world)
		world.queue_free()
	world = _pending
	_pending = null
	add_child(world)
	if world.has_method(&"create_atmosphere"):
		var sky: Node = world.call(&"create_atmosphere")
		if sky:
			world.add_child(sky)
	user.global_transform = WorldContract.find_anchor(world, "arrival").global_transform
	var view := world.get_node_or_null("shot_arrival") as Camera3D
	if view:
		_camera.far = view.far
		_camera.fov = view.fov
	_camera.make_current()
	binder = DeskBinder.new()
	world.add_child(binder)
	binder.mount(_session, world)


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
	var target := _last_world if not _last_world.is_empty() else initial_world
	var path := "res://worlds/%s/%s.tscn" % [target, target]
	var to_target := not target.is_empty() and target != &"testbench" and world \
		and world.scene_file_path != path and ResourceLoader.exists(path)
	switch_to(target if to_target else &"testbench")
