extends SceneTree

const FINISHES: Array[String] = [
	"limestone_tile",
	"lime_plaster",
	"coastal_cedar",
	"terracotta_tile",
	"cliff_limestone",
	"coastal_rug",
]


# Match Meridian/Vinter encoding: BC7 albedo+roughness, BC5 tangent normal, BC4 AO.
func pack_map(source: String, finish: String, suffix: String, directory: String) -> Error:
	var map_name := "%s_%s" % [finish, suffix]
	var image := Image.load_from_file(source.path_join(map_name + ".png"))
	if not image or image.generate_mipmaps(suffix == "normal") != OK:
		return ERR_INVALID_DATA
	var texture := PortableCompressedTexture2D.new()
	texture.set_keep_compressed_buffer(true)
	if suffix == "color":
		texture.create_from_image(image, PortableCompressedTexture2D.COMPRESSION_MODE_BPTC)
	else:
		image.convert(Image.FORMAT_RG8 if suffix == "normal" else Image.FORMAT_R8)
		texture.create_from_image(image, PortableCompressedTexture2D.COMPRESSION_MODE_S3TC)
	var path := directory.path_join(map_name + ".res")
	return ResourceSaver.save(texture, path, ResourceSaver.FLAG_COMPRESS)


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("Pass the directory of baked PNGs after --, optionally followed by finish names")
		quit(1)
		return
	var source := args[0]
	var targets: Array[String] = []
	if args.size() == 1:
		targets = FINISHES
	else:
		for i in range(1, args.size()):
			var finish := args[i]
			if finish not in FINISHES:
				push_error("Unknown Costa finish: " + finish)
				quit(1)
				return
			targets.append(finish)
	var directory := "res://decor/finishes"
	for finish: String in targets:
		for suffix: String in ["color", "normal", "ao"]:
			if pack_map(source, finish, suffix, directory) != OK:
				push_error("Cannot pack %s %s" % [finish, suffix])
				quit(1)
				return
	quit(0)
