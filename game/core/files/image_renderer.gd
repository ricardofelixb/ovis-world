extends Control

## Shows PNG, JPEG and WebP pictures in the file viewer, scaled down to fit and never up.

const MIMES: Array[String] = ["image/png", "image/jpeg", "image/webp"]
const MAX_SIDE := 16384 # What common graphics cards take as one texture.
const MAX_PIXELS := 40_000_000 # An 8K screenshot fits. Decoded, this is about 200 MB.

var _texture: ImageTexture


static func takes(info: Dictionary) -> bool:
	return info.kind == "image" and info.mime in MIMES


## Runs on a worker thread. The bytes decide the format, whatever the name says.
static func decode(bytes: PackedByteArray) -> Dictionary:
	var format := _format(bytes)
	# Bit 1 of an extended WebP header announces an animation, which Godot can't decode.
	if format.is_empty() or (format == "webp" and bytes.size() > 20 and bytes[15] == 0x58 and bytes[20] & 2):
		return {"error":"unsupported"}
	var size := measure(bytes)
	if size.x < 1 or size.y < 1:
		return {"error":"failed"}
	if maxi(size.x, size.y) > MAX_SIDE or size.x * size.y > MAX_PIXELS:
		return {"error":"too_large"}
	var image := Image.new()
	var status := image.load_png_from_buffer(bytes) if format == "png" \
		else image.load_jpg_from_buffer(bytes) if format == "jpg" else image.load_webp_from_buffer(bytes)
	if status != OK or image.is_empty():
		return {"error":"failed"}
	image.convert(Image.FORMAT_RGBA8)
	image.generate_mipmaps()
	return {"content":image}


static func _format(bytes: PackedByteArray) -> String:
	if bytes.slice(0, 8) == PackedByteArray([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]):
		return "png"
	if bytes.slice(0, 3) == PackedByteArray([0xff, 0xd8, 0xff]):
		return "jpg"
	if bytes.slice(0, 4) == "RIFF".to_ascii_buffer() and bytes.slice(8, 12) == "WEBP".to_ascii_buffer():
		return "webp"
	return ""


## The dimensions a picture's header states, or zero. Never decodes, so a small file can't unpack into huge memory.
static func measure(bytes: PackedByteArray) -> Vector2i:
	match _format(bytes):
		"png":
			if bytes.size() >= 33 and bytes.slice(12, 16) == "IHDR".to_ascii_buffer():
				return Vector2i(_big_endian(bytes, 16) << 16 | _big_endian(bytes, 18), _big_endian(bytes, 20) << 16 | _big_endian(bytes, 22))
		"jpg":
			return _measure_jpg(bytes)
		"webp":
			if bytes.size() < 30:
				return Vector2i.ZERO
			match bytes.slice(12, 16).get_string_from_ascii():
				"VP8X":
					return Vector2i(bytes.decode_u32(24) & 0xffffff, bytes.decode_u32(26) >> 8) + Vector2i.ONE
				"VP8L":
					var bits := bytes.decode_u32(21)
					return Vector2i(bits & 0x3fff, bits >> 14 & 0x3fff) + Vector2i.ONE
				"VP8 ":
					return Vector2i(bytes.decode_u16(26) & 0x3fff, bytes.decode_u16(28) & 0x3fff)
	return Vector2i.ZERO


# Walks the segments up to the frame header, past any embedded thumbnail.
static func _measure_jpg(bytes: PackedByteArray) -> Vector2i:
	var at := 2
	while at + 9 <= bytes.size() and bytes[at] == 0xff:
		var marker := bytes[at + 1]
		if marker == 0xff: # Padding.
			at += 1
		elif marker >= 0xc0 and marker <= 0xcf and marker not in [0xc4, 0xc8, 0xcc]:
			return Vector2i(_big_endian(bytes, at + 7), _big_endian(bytes, at + 5))
		else:
			at += 2 + _big_endian(bytes, at + 2)
	return Vector2i.ZERO


static func _big_endian(bytes: PackedByteArray, at: int) -> int:
	return bytes[at] << 8 | bytes[at + 1]


func present(image: Image, _file_name: String, _line: int) -> void:
	_texture = ImageTexture.create_from_image(image)
	texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	queue_redraw()


func picture_rect() -> Rect2:
	var real := _texture.get_size()
	var shown := (real * minf(1.0, minf(size.x / real.x, size.y / real.y))).round()
	return Rect2(((size - shown) / 2).round(), shown)


func _draw() -> void:
	if _texture:
		draw_texture_rect(_texture, picture_rect(), false)
