# tools/godot.sh --headless --path game --script ../art/meridian/desk/floor_shadow.gd
# One black albedo mask in Folio-local X/Z metres. Keep the edges clear of the decal atlas border.
extends SceneTree

const OUTPUT := "res://worlds/meridian/desk/floor_shadow.res"
const SIZE := 512
const SPAN := 3.2


func _initialize() -> void:
	var mask := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	for y in SIZE:
		for x in SIZE:
			var point := ((Vector2(x, y) + Vector2.ONE * 0.5) / SIZE - Vector2.ONE * 0.5) * SPAN
			# SM_Joinery top is 2.14 by 0.84 m. Blur past its perimeter, rounding the corners.
			var d := (point.abs() - Vector2(0.64, 0.06)).max(Vector2.ZERO)
			var light := 1.0 - 0.55 * exp(-d.length_squared() / 0.23)
			# Centres and offsets of the four glides on each mesh at y = 0 in folio.scn.
			light *= _feet(point, Vector2(0.948, 0.331), 0.036)
			for seat: Vector2 in [Vector2(0, 0.65), Vector2(0.56, -0.63)]:
				var local := point - seat
				light *= 1.0 - 0.44 * exp(-local.length_squared() / 0.075)
				light *= _feet(local, Vector2(0.13774, 0.13774), 0.02)
			var fade := smoothstep(0.0, 0.3, SPAN * 0.5 - maxf(absf(point.x), absf(point.y)))
			mask.set_pixel(x, y, Color(0, 0, 0, (1.0 - light) * fade))
	quit(ResourceSaver.save(ImageTexture.create_from_image(mask), OUTPUT, ResourceSaver.FLAG_COMPRESS))


# Fold into one quadrant. A tight core at the glide blends into a wider penumbra.
func _feet(point: Vector2, offset: Vector2, radius: float) -> float:
	var r := point.abs().distance_squared_to(offset) / (radius * radius)
	return 1.0 - 0.50 * exp(-r) - 0.36 * exp(-r / 14.0)
