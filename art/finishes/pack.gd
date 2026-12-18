extends SceneTree

# Keep normal components independent with BC5 and use BC4 for single-channel AO.
func pack_map(source: String, finish: String, suffix: String) -> Error:
	var name := "%s_%s" % [finish, suffix]
	var image := Image.load_from_file(source.path_join(name + ".png"))
	if not image or image.generate_mipmaps(suffix == "normal") != OK:
		return ERR_INVALID_DATA
	var texture := PortableCompressedTexture2D.new()
	texture.set_keep_compressed_buffer(true)
	if suffix == "color":
		texture.create_from_image(image, PortableCompressedTexture2D.COMPRESSION_MODE_BPTC)
	else:
		image.convert(Image.FORMAT_RG8 if suffix == "normal" else Image.FORMAT_R8)
		texture.create_from_image(image, PortableCompressedTexture2D.COMPRESSION_MODE_S3TC)
	var path := "res://decor/finishes/%s.res" % name
	return ResourceSaver.save(texture, path, ResourceSaver.FLAG_COMPRESS)

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		push_error("Pass the directory of baked PNGs after --")
		quit(1)
		return
	for finish in ["oak", "walnut", "concrete", "travertine", "felt"]:
		var maps := ["color", "normal"]
		if finish in ["concrete", "travertine"]:
			maps.append("ao")
		for suffix in maps:
			if pack_map(args[0], finish, suffix) != OK:
				push_error("Cannot pack %s %s" % [finish, suffix])
				quit(1)
				return
	quit(0)
