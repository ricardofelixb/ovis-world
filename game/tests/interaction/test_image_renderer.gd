extends "res://tests/case.gd"

const ImageRenderer = preload("res://core/files/image_renderer.gd")


## A PNG header that promises these dimensions, with nothing behind it.
func _huge(width: int, height: int) -> PackedByteArray:
	var png := Image.create_empty(1, 1, false, Image.FORMAT_RGB8).save_png_to_buffer()
	for i in 4:
		png[16 + i] = width >> (24 - 8 * i) & 0xff
		png[20 + i] = height >> (24 - 8 * i) & 0xff
	return png


func test_image_dimensions_come_from_the_bytes_before_decoding() -> void:
	var image := Image.create_empty(300, 170, false, Image.FORMAT_RGB8)
	var clear := Image.create_empty(300, 170, false, Image.FORMAT_RGBA8)
	for bytes: PackedByteArray in [image.save_png_to_buffer(), image.save_jpg_to_buffer(), image.save_webp_to_buffer(),
			image.save_webp_to_buffer(true), clear.save_webp_to_buffer(), clear.save_webp_to_buffer(true)]:
		check(ImageRenderer.measure(bytes) == Vector2i(300, 170), "measures %s" % bytes.slice(0, 16).hex_encode())
		var decoded: Image = ImageRenderer.decode(bytes).get("content")
		check(decoded and decoded.get_size() == Vector2i(300, 170), "decodes it")
		# No cut may read past the end or count as a picture.
		for size: int in [0, 1, 3, 11, 12, 16, 20, 24]:
			check(ImageRenderer.measure(bytes.slice(0, size)) == Vector2i.ZERO, "a header cut at %d has no size" % size)
	# The extended WebP header holds its own canvas size, and may announce frames.
	var extended := "RIFF".to_ascii_buffer() + "00000000".hex_decode() + "WEBPVP8X".to_ascii_buffer() + "0a00000000000000ffff00ffff00".hex_decode()
	check(ImageRenderer.measure(extended) == Vector2i(65536, 65536), "reads the canvas size")
	check(ImageRenderer.decode(extended) == {"error":"too_large"}, "and refuses it")
	extended[20] = 2
	check(ImageRenderer.decode(extended) == {"error":"unsupported"}, "an animation has no preview yet")
	for size: Vector2i in [Vector2i(60000, 60000), Vector2i(20000, 1), Vector2i(8000, 8000)]:
		check(ImageRenderer.decode(_huge(size.x, size.y)) == {"error":"too_large"}, "refuses %s" % size)
	check(ImageRenderer.decode(_huge(0, 5)) == {"error":"failed"}, "refuses an empty picture")
	for other: String in ["", "GIF89a", "<svg xmlns=", "RIFF1234WAVEfmt ", "plain text that is long enough"]:
		check(ImageRenderer.decode(other.to_ascii_buffer()) == {"error":"unsupported"}, "not a picture: " + other)
