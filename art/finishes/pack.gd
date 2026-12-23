extends SceneTree

# Keep normal components independent with BC5 and use BC4 for single-channel AO.
func pack_map(source: String, finish: String, suffix: String, directory: String) -> Error:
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
	var path := directory.path_join(name + ".res")
	return ResourceSaver.save(texture, path, ResourceSaver.FLAG_COMPRESS)

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var directory := "res://decor/finishes"
	var finishes := ["concrete", "travertine", "felt"]
	if args.size() == 2 and args[1] == "meridian":
		directory = "res://worlds/meridian"
		finishes = ["bindings", "twill"]
	elif args.size() == 2 and args[1] in ["oak", "walnut"]:
		finishes = [args[1]]
	elif args.size() != 1:
		push_error("Pass the directory of baked PNGs after --, optionally followed by meridian, oak or walnut")
		quit(1)
		return
	for finish: String in finishes:
		var maps := ["color", "normal"]
		if finish in ["concrete", "travertine"]:
			maps.append("ao")
		for suffix: String in maps:
			if pack_map(args[0], finish, suffix, directory) != OK:
				push_error("Cannot pack %s %s" % [finish, suffix])
				quit(1)
				return
	quit(0)
