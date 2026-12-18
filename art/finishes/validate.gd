extends SceneTree

# Metres covered by a single repeat on UVs measured in metres.
const TILES := {
	"oak": Vector2(2.88, 1.44),
	"walnut": Vector2(1.6, 0.8),
	"concrete": Vector2(2.4, 1.2),
	"travertine": Vector2(1.2, 0.6),
	"felt": Vector2(0.24, 0.24),
}

func _initialize() -> void:
	for finish in TILES:
		var path := "res://decor/finishes/%s.tres" % finish
		var mat := load(path) as StandardMaterial3D
		if not mat or not mat.texture_repeat or not mat.normal_enabled:
			push_error("Missing or incomplete material: " + path)
			quit(1)
			return
		var scale := Vector2(mat.uv1_scale.x, mat.uv1_scale.y)
		if not (scale * TILES[finish]).is_equal_approx(Vector2.ONE):
			push_error("Wrong metric repeat: " + path)
			quit(1)
			return
		for map in [mat.albedo_texture, mat.normal_texture, mat.roughness_texture]:
			if not map or not map.get_image().has_mipmaps():
				push_error("Missing map or mip chain: " + path)
				quit(1)
				return
		print(finish, " ", TILES[finish], " m, ", mat.albedo_texture.get_size(), " px")
	quit(0)
