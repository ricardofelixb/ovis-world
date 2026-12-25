extends SceneTree

const District = preload("res://decor/district/district.gd")
const WorldContract = preload("res://core/world_contract.gd")
const SessionState = preload("res://core/session.gd")
const Presets = preload("res://core/settings/presets.gd")
const WARMUP := 30


# Load the scene directly: no interactive camera, world switch or live session startup.
static func prepare(view: Viewport, session: SessionState, shot: Dictionary) -> Camera3D:
	var world_name := str(shot.world)
	var path := "res://worlds/meridian/desk/studio.tscn" if world_name == "studio" else "res://worlds/%s/%s.tscn" % [world_name, world_name]
	if (world_name != "studio" and (not world_name.is_valid_ascii_identifier() or not ResourceLoader.exists(path))) or shot.preset not in Presets.ROWS:
		return null
	if shot.fixture not in ["empty", "desk", "sheep"]:
		return null
	var weather_seed: int = shot.seed
	seed(weather_seed)
	view.use_taa = false
	if world_name == "testbench" or shot.fixture == "sheep":
		Presets.apply_sampling(view, str(shot.preset))
	if shot.fixture == "sheep":
		return preload("res://characters/sheep/turntable.gd").prepare(view, shot)
	session.focus("fixture:desk" if shot.fixture == "desk" else "")
	var scene := load(path) as PackedScene
	if not scene:
		return null
	var world := scene.instantiate() as Node3D
	if world_name != "studio" and not WorldContract.validate(world).is_empty():
		world.free()
		return null
	var camera := _shot_camera(world, shot)
	if not camera:
		world.free()
		return null
	if shot.fixture == "desk":
		var slot := WorldContract.find_anchor(world, "desk_slot_*")
		slot.set_meta(&"agent_key", session.focused_agent_key)
	view.add_child(world)
	if world_name == "studio":
		session.graphics.select(str(shot.preset))
		session.graphics.apply(view, view.find_world_3d().environment)
	world.call(&"set_time_weather", shot.time, StringName(str(shot.weather)))
	if WorldContract.is_playable(world):
		if world.has_node("District"):
			var district := world.get_node("District") as District
			var still: bool = shot.get("reduced_motion", true)
			district.set_reduced_motion(still)
		session.graphics.select(str(shot.preset))
		session.graphics.apply(view, view.find_world_3d().environment)
	camera.make_current()
	if shot.get("atmosphere", false) and world.has_method(&"create_atmosphere"):
		var sky: Node = world.call(&"create_atmosphere")
		if sky:
			world.add_child(sky)
			var hour: float = shot.time
			var freeze: bool = shot.get("reduced_motion", true)
			if sky.has_method(&"capture"):
				sky.call(&"capture", hour, StringName(str(shot.weather)), freeze)
	return camera


static func _shot_camera(world: Node3D, shot: Dictionary) -> Camera3D:
	var id := str(shot.camera)
	if not id.begins_with("shot_"):
		return null
	if shot.world != "testbench" and shot.fixture == "desk":
		var desk: Node3D = world.call(&"mount_default_desk") if world.has_method(&"mount_default_desk") else preload("res://worlds/meridian/desk/hero_desk.gd").mount(world)
		var focus := preload("res://worlds/meridian/desk/closeups.gd").camera_for(desk, id) if desk else null
		if focus:
			return focus
	var cameras := world.find_children(id, "Camera3D", true, false)
	return cameras[0] as Camera3D if cameras.size() == 1 else null


func _initialize() -> void:
	await process_frame
	var args := OS.get_cmdline_user_args()
	var shot: Dictionary = JSON.parse_string(args[0])
	var view := SubViewport.new()
	var dimensions := str(shot.resolution).split("x")
	view.size = Vector2i(dimensions[0].to_int(), dimensions[1].to_int())
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var session := root.get_node("Session") as SessionState
	var route := preload("wayfinding.gd").new() if shot.fixture == "wayfinding" else null
	var camera := route.prepare(view, session, shot) if route else prepare(view, session, shot)
	if not camera:
		printerr("Cannot prepare shot: ", shot)
		quit(1)
		return
	var sheep: RefCounted
	if shot.get("sheep", false):
		sheep = (load("res://core/shots/sheep_motion.gd") as GDScript).new(camera, shot.clip)
	for frame in WARMUP:
		await RenderingServer.frame_post_draw
	if not shot.has("clip"):
		if route and shot.id == "reading":
			route.approach()
			for tick in 320:
				route.advance()
			for frame in WARMUP:
				await RenderingServer.frame_post_draw
		quit(view.get_texture().get_image().save_png(args[1]))
		return
	var sky := view.find_child("Atmosphere", true, false)
	var start := camera.global_transform
	var frames: int = shot.frames
	for frame in frames:
		if sheep:
			sheep.call("sample", frame)
		var t := float(frame) / (frames - 1)
		match shot.clip:
			"dusk-transition":
				if sky and sky.has_method(&"dusk"):
					sky.call(&"dusk", t)
			"harness-orbit":
				camera.global_transform = start.rotated(Vector3.UP, TAU * t)
			"arrival", "approach":
				route.frame(str(shot.clip), frame)
			"reactions":
				camera.global_transform = start.translated_local(Vector3.RIGHT * sin(TAU * t) * 0.1)
		await RenderingServer.frame_post_draw
		var path := args[1].path_join("%04d.png" % frame)
		if view.get_texture().get_image().save_png(path) != OK:
			quit(1)
			return
	quit()
