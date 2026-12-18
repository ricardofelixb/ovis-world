extends SceneTree

const WorldContract = preload("res://core/world_contract.gd")
const SessionState = preload("res://core/session.gd")
const MSAA := {"low": Viewport.MSAA_2X, "medium": Viewport.MSAA_4X,
	"high": Viewport.MSAA_4X, "ultra": Viewport.MSAA_8X}
const WARMUP := 30


# Load the scene directly: no interactive camera, world switch or live session startup.
static func prepare(view: Viewport, session: SessionState, shot: Dictionary) -> Camera3D:
	if shot.world not in ["testbench", "meridian"] or shot.preset not in MSAA:
		return null
	if shot.fixture not in ["empty", "desk"]:
		return null
	var weather_seed: int = shot.seed
	seed(weather_seed)
	view.use_taa = false
	view.msaa_3d = MSAA[shot.preset]
	view.scaling_3d_scale = 0.77 if shot.preset == "low" else 1.0
	session.focus("fixture:desk" if shot.fixture == "desk" else "")
	var scene := load("res://worlds/%s/%s.tscn" % [shot.world, shot.world]) as PackedScene
	if not scene:
		return null
	var world := scene.instantiate() as Node3D
	if not WorldContract.validate(world).is_empty():
		world.free()
		return null
	var cameras := world.find_children(str(shot.camera), "Camera3D", true, false)
	if cameras.size() != 1 or not str(shot.camera).begins_with("shot_"):
		world.free()
		return null
	var camera := cameras[0] as Camera3D
	if shot.fixture == "desk":
		var slot := world.find_children("desk_slot_?*", "Node3D", true, false)[0]
		slot.set_meta(&"agent_key", session.focused_agent_key)
	view.add_child(world)
	world.call(&"set_time_weather", shot.time, StringName(str(shot.weather)))
	camera.make_current()
	return camera


func _initialize() -> void:
	await process_frame
	var args := OS.get_cmdline_user_args()
	var shot: Dictionary = JSON.parse_string(args[0])
	var view := SubViewport.new()
	var dimensions := str(shot.resolution).split("x")
	view.size = Vector2i(dimensions[0].to_int(), dimensions[1].to_int())
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var camera := prepare(view, root.get_node("Session") as SessionState, shot)
	if not camera:
		printerr("Cannot prepare shot: ", shot)
		quit(1)
		return
	for frame in WARMUP:
		await RenderingServer.frame_post_draw
	var image := view.get_texture().get_image()
	quit(image.save_png(args[1]))
