extends Node3D

signal world_ready(world: Node3D)
signal world_refused(world_id: StringName, missing: PackedStringArray)

const WorldContract = preload("res://core/world_contract.gd")
const SessionState = preload("res://core/session.gd")
const DeskBinder = preload("res://core/presentation/desk_binder.gd")
const FADE_SECONDS := 0.3

@export var initial_world: StringName
var user := Node3D.new()
const Rig = preload("res://xr/rig.gd")
var rig: Rig
var world: Node3D
var binder: DeskBinder
var current_world_id: StringName
var _camera := Camera3D.new()
var _curtain := ColorRect.new()
var _pending: Node3D
var _pending_id: StringName
var _switching := false
var _last_world: StringName
@onready var _session := get_node("/root/Session") as SessionState


func _ready() -> void:
	add_child(user)
	user.add_child(_camera)
	_camera.position.y = 1.65
	var layer := CanvasLayer.new()
	layer.layer = 10
	add_child(layer)
	layer.add_child(_curtain)
	_curtain.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_curtain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_curtain.color = Color(0, 0, 0, 0)
	if rig:
		user.add_child(rig)
		switch_to(&"meridian")
	elif not initial_world.is_empty():
		var saved := StringName(_session.comfort.world) if _session and _session.comfort else initial_world
		switch_to_initial(saved, initial_world)


func is_switching() -> bool:
	return _switching


func switch_to_initial(preferred: StringName, fallback: StringName = WorldContract.DEFAULT_WORLD) -> void:
	if rig or _switching:
		return
	if not preferred.is_empty() and preferred != fallback:
		var candidate := _load_validated(preferred, false)
		if candidate and WorldContract.is_playable(candidate):
			_pending = candidate
			_pending_id = preferred
			if preferred != &"testbench":
				_last_world = preferred
			_switching = true
			_swap_world()
			_switching = false
			world_ready.emit(world)
			return
		if candidate:
			candidate.free()
	if not fallback.is_empty():
		switch_to(fallback)


func switch_to(world_id: StringName) -> void:
	if _switching or (rig and world):
		return
	var next := _load_validated(world_id, true)
	if not next:
		return
	_pending = next
	_pending_id = world_id
	if world_id != &"testbench":
		_last_world = world_id
	_switching = true
	var fade := world != null and not _session.reduced_motion
	if fade:
		await _fade_to(1.0)
		if not is_inside_tree() or not _pending:
			_switching = false
			return
	_swap_world()
	world_ready.emit(world)
	if fade and is_inside_tree():
		await _fade_to(0.0)
	_switching = false


func _load_validated(world_id: StringName, emit_refused := true) -> Node3D:
	var path := "res://worlds/%s/%s.tscn" % [world_id, world_id]
	if not String(world_id).is_valid_ascii_identifier() or not ResourceLoader.exists(path):
		if emit_refused:
			world_refused.emit(world_id, PackedStringArray([path]))
		return null
	var scene := load(path) as PackedScene
	var candidate := scene.instantiate() if scene else null
	var next := candidate as Node3D
	var missing := WorldContract.validate(next) if next else PackedStringArray(["Node3D"])
	if not missing.is_empty():
		if candidate:
			candidate.free()
		if emit_refused:
			world_refused.emit(world_id, missing)
		return null
	if next.has_method(&"mount_default_desk"):
		next.call(&"mount_default_desk")
	return next


func _swap_world() -> void:
	if world:
		remove_child(world)
		world.queue_free()
	world = _pending
	current_world_id = _pending_id
	_pending = null
	_pending_id = &""
	add_child(world)
	if world.has_method(&"create_atmosphere"):
		var sky: Node = world.call(&"create_atmosphere")
		if sky:
			world.add_child(sky)
	_camera.transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.65, 0))
	user.global_transform = WorldContract.find_anchor(world, "arrival").global_transform
	var view := world.get_node_or_null("shot_arrival") as Camera3D
	if view:
		_camera.far = view.far
		_camera.fov = view.fov
	if not rig:
		_camera.make_current()
	binder = DeskBinder.new()
	if rig:
		binder.range_eye = rig.eye
	world.add_child(binder)
	binder.mount(_session, world)


func restore_desktop() -> void:
	if not rig:
		return
	# Cut directly, never fade or leave the old Desktop attached to Session.
	remove_child(world)
	world.queue_free()
	world = null
	rig.free()
	rig = null
	_camera.make_current()
	switch_to_initial(StringName(_session.comfort.world), initial_world)


func _fade_to(alpha: float) -> void:
	var tween := create_tween()
	tween.tween_property(_curtain, "color:a", alpha, FADE_SECONDS)
	await tween.finished


func _exit_tree() -> void:
	if _pending:
		_pending.free()
		_pending = null
	_pending_id = &""


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if not OS.is_debug_build() or not key or key.keycode != KEY_F7 or not key.pressed or key.echo:
		return
	var target := _last_world if not _last_world.is_empty() else initial_world
	var path := "res://worlds/%s/%s.tscn" % [target, target]
	var to_target := not target.is_empty() and target != &"testbench" and world \
		and world.scene_file_path != path and ResourceLoader.exists(path)
	switch_to(target if to_target else &"testbench")
