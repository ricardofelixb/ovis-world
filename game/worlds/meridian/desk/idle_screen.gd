extends Node2D

var address := "01"


# Local idle card. The terminal can replace the contents of the same viewport.
func _draw() -> void:
	var paper := Color("ffedcc")
	var gold := Color("efae66")
	var grid := Color("345157")
	var font := ThemeDB.fallback_font
	draw_rect(Rect2(0, 0, 1920, 1080), Color("102328"))
	for i in range(120, 1820, 80):
		for j in range(220, 890, 80):
			draw_circle(Vector2(i, j), 2, grid)
	for y: int in [154, 926]:
		draw_line(Vector2(96, y), Vector2(1824, y), grid, 3)
	draw_string(font, Vector2(96, 102), "M E R I D I A N", 0, -1, 36, gold)
	draw_string(font, Vector2(1570, 102), "O B S E R V A T O R Y", 0, -1, 24, paper)
	draw_string(font, Vector2(96, 503), "Reading Room" if address == "01" else "Folio " + address, 0, -1, 114, paper)
	draw_string(font, Vector2(102, 610), "S T A T I O N     /     " + address, 0, -1, 38, gold)
	draw_string(font, Vector2(96, 1017), "Desk ready", 0, -1, 38, paper)
	_draw_rosette(Vector2(1430, 540), gold, grid, paper)


func _draw_rosette(centre: Vector2, gold: Color, grid: Color, paper: Color) -> void:
	draw_arc(centre, 305, 0, TAU, 180, grid, 2, true)
	for i in 16:
		var radius := Vector2.RIGHT.rotated(TAU * i / 16)
		draw_line(centre + radius * 280, centre + radius * 326, gold, 3, true)
		draw_arc(centre + radius * 120, 154, 0, TAU, 128, gold, 2, true)
	draw_circle(centre, 22, paper)
