extends "res://tests/case.gd"

const SELVA_FINISHES := {
	"mossy_rock": {"tile": Vector2(3.0, 3.0), "size": Vector2i(2048, 2048)},
	"jungle_ground": {"tile": Vector2(1.3, 1.3), "size": Vector2i(2048, 2048)},
	"teak": {"tile": Vector2(2.0, 2.0), "size": Vector2i(2048, 2048)},
	"bark": {"tile": Vector2(1.0, 1.0), "size": Vector2i(1024, 1024)},
	"rattan": {"tile": Vector2(1.85, 1.85), "size": Vector2i(1024, 1024)},
	"jute_rug": {"tile": Vector2(0.26875387, 0.26719999), "size": Vector2i(1024, 1024)},
}


func test_selva_finishes_pack_compressed_pbr_maps_at_metric_scale() -> void:
	for finish: String in SELVA_FINISHES:
		var spec: Dictionary = SELVA_FINISHES[finish]
		var path := "res://decor/finishes/%s.tres" % finish
		var mat := load(path) as StandardMaterial3D
		check(mat != null, "Loads StandardMaterial3D: " + path)
		if mat == null:
			continue
		check(mat.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED,
			"Transparency stays off (alpha is roughness): " + finish)
		check(mat.texture_repeat, "Tileable repeat enabled: " + finish)
		check(mat.texture_filter == BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC,
			"Anisotropic mipmap filtering: " + finish)
		check(mat.roughness_texture == mat.albedo_texture
			and mat.roughness_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_ALPHA,
			"Roughness packed in albedo alpha: " + finish)
		check(mat.normal_enabled and mat.normal_texture != null,
			"Normal map enabled: " + finish)
		check(mat.ao_enabled and mat.ao_texture != null
			and mat.ao_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_RED,
			"AO packed in red channel: " + finish)

		var expected_size: Vector2i = spec["size"]
		var color_tex := mat.albedo_texture as PortableCompressedTexture2D
		var normal_tex := mat.normal_texture as PortableCompressedTexture2D
		var ao_tex := mat.ao_texture as PortableCompressedTexture2D
		check(color_tex != null and normal_tex != null and ao_tex != null,
			"PortableCompressedTexture2D maps: " + finish)
		if color_tex == null or normal_tex == null or ao_tex == null:
			continue
		for tex: PortableCompressedTexture2D in [color_tex, normal_tex, ao_tex]:
			var img := tex.get_image()
			check(img != null and img.has_mipmaps(), "Mipmapped image: " + finish)
			check(tex.get_size() == Vector2(expected_size),
				"Expected resolution %s for %s, got %s" % [expected_size, finish, tex.get_size()])
		check(color_tex.get_compression_mode() == PortableCompressedTexture2D.COMPRESSION_MODE_BPTC,
			"BC7 color+roughness compression: " + finish)
		check(normal_tex.get_compression_mode() == PortableCompressedTexture2D.COMPRESSION_MODE_S3TC,
			"BC5 normal compression: " + finish)
		check(ao_tex.get_compression_mode() == PortableCompressedTexture2D.COMPRESSION_MODE_S3TC,
			"BC4 AO compression: " + finish)
		check(color_tex.get_format() == Image.FORMAT_BPTC_RGBA, "BPTC RGBA format: " + finish)
		check(normal_tex.get_format() == Image.FORMAT_RGTC_RG, "RGTC RG (BC5) format: " + finish)
		check(ao_tex.get_format() == Image.FORMAT_RGTC_R, "RGTC R (BC4) format: " + finish)

		var uv_scale := Vector2(mat.uv1_scale.x, mat.uv1_scale.y)
		var tile: Vector2 = spec["tile"]
		check((uv_scale * tile).is_equal_approx(Vector2.ONE),
			"Metric uv1_scale matches %s m tile for %s" % [tile, finish])
