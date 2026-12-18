extends RefCounted

const ROWS := {
	"low": {"msaa": Viewport.MSAA_2X, "atlas": 1024, "effects": false, "fog": 0.0,
		"glow": false, "scale": 0.77, "mode": Viewport.SCALING_3D_MODE_FSR2},
	"medium": {"msaa": Viewport.MSAA_4X, "atlas": 2048, "effects": false, "fog": 0.005,
		"glow": true, "scale": 1.0, "mode": Viewport.SCALING_3D_MODE_BILINEAR},
	"high": {"msaa": Viewport.MSAA_4X, "atlas": 4096, "effects": true, "fog": 0.01,
		"glow": true, "scale": 1.0, "mode": Viewport.SCALING_3D_MODE_BILINEAR},
	"ultra": {"msaa": Viewport.MSAA_8X, "atlas": 8192, "effects": true, "fog": 0.02,
		"glow": true, "scale": 1.0, "mode": Viewport.SCALING_3D_MODE_BILINEAR},
}
const TOGGLES := {"ssao": "Ambient occlusion", "ssil": "Indirect lighting", "ssr": "Reflections", "glow": "Glow"}

const WEATHER := [&"live", &"clear", &"overcast", &"drizzle", &"rain"]
var weather := &"live"
var reduce_flashes := false
var preset := "high"
var overrides: Dictionary[String, bool] = {}
var _path: String


func _init(path := "user://settings.cfg") -> void:
	_path = path
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return
	select(str(config.get_value("graphics", "preset", preset)))
	var sky := StringName(str(config.get_value("graphics", "weather", weather)))
	if sky in WEATHER:
		weather = sky
	reduce_flashes = config.get_value("graphics", "reduce_flashes", false) == true
	for key: String in TOGGLES:
		var value: Variant = config.get_value("graphics", key, "")
		if value is bool:
			overrides[key] = value


func select(value: String) -> void:
	if value in ROWS:
		preset = value
		overrides.clear()


func save() -> Error:
	var config := ConfigFile.new()
	var error := config.load(_path)
	if error not in [OK, ERR_FILE_NOT_FOUND]:
		return error
	config.set_value("graphics", "preset", preset)
	config.set_value("graphics", "weather", weather)
	config.set_value("graphics", "reduce_flashes", reduce_flashes)
	for key: String in TOGGLES:
		config.set_value("graphics", key, overrides.get(key))
	return config.save(_path)


func enabled(key: String) -> bool:
	var row: Dictionary = ROWS[preset]
	return overrides.get(key, row.glow if key == "glow" else row.effects)


func apply(view: Viewport, room: Environment) -> void:
	var row: Dictionary = ROWS[preset]
	view.msaa_3d = row.msaa
	view.positional_shadow_atlas_size = row.atlas
	RenderingServer.directional_shadow_atlas_set_size(view.positional_shadow_atlas_size, true)
	view.scaling_3d_mode = row.mode
	view.scaling_3d_scale = row.scale
	if room:
		room.ssao_enabled = enabled("ssao")
		room.ssil_enabled = enabled("ssil")
		room.ssr_enabled = enabled("ssr")
		room.glow_enabled = enabled("glow")
		room.volumetric_fog_enabled = row.fog > 0.0
		room.volumetric_fog_density = row.fog
