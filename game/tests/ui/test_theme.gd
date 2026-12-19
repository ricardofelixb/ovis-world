extends "res://tests/case.gd"

const UiTheme = preload("res://core/ui/theme.gd")

const STANDARD_TYPES: PackedStringArray = [
	"PanelContainer", "Panel", "Button", "LineEdit", "OptionButton",
	"PopupMenu", "ItemList", "CheckBox", "HSlider", "VScrollBar",
	"HScrollBar", "TooltipPanel", "Label",
]


func _check_sharp(box: StyleBoxFlat, label: String) -> void:
	check(box != null, label + " exists")
	if not box:
		return
	check(box.corner_radius_top_left == 0
		and box.corner_radius_top_right == 0
		and box.corner_radius_bottom_right == 0
		and box.corner_radius_bottom_left == 0,
		"%s has 0px corners (got %d,%d,%d,%d)" % [
			label,
			box.corner_radius_top_left,
			box.corner_radius_top_right,
			box.corner_radius_bottom_right,
			box.corner_radius_bottom_left,
		])


func test_corner_radius_and_palette() -> void:
	check(UiTheme.CORNER_RADIUS == 0, "canonical corner radius is 0")
	check(UiTheme.INK == Color("101c20"), "INK matches Meridian palette")
	check(UiTheme.BRASS == Color("ffda92"), "BRASS matches Meridian palette")
	check(UiTheme.IVORY == Color("fff3dc"), "IVORY matches Meridian palette")
	check(UiTheme.RIM == Color("b48a57"), "RIM matches Meridian palette")
	check(UiTheme.SURFACE.a > 0.9 and UiTheme.CONTROL.a > 0.9 and UiTheme.INPUT.a > 0.9,
		"shared surface and control tones defined")


func test_box_builder_defaults_to_sharp_corners() -> void:
	var plain := UiTheme.box(UiTheme.INK)
	_check_sharp(plain, "plain box")
	check(plain.bg_color == UiTheme.INK, "plain box sets bg_color")
	check(plain.border_width_left == 0 and plain.border_width_top == 0, "transparent border leaves border_width 0")

	var framed := UiTheme.box(UiTheme.INK, UiTheme.RIM, 12, 2, 10, Color(0, 0, 0, 0.5))
	_check_sharp(framed, "framed box")
	check(framed.border_color == UiTheme.RIM, "framed box sets border_color")
	check(framed.border_width_left == 2 and framed.border_width_right == 2
		and framed.border_width_top == 2 and framed.border_width_bottom == 2,
		"framed box sets border width on all sides")
	check(framed.content_margin_left == 12.0 and framed.content_margin_bottom == 12.0,
		"framed box sets content margins")
	check(framed.shadow_size == 10 and framed.shadow_color == Color(0, 0, 0, 0.5),
		"framed box sets shadow properties")

	var custom_radius := UiTheme.box(UiTheme.INK, UiTheme.RIM, 0, 1, 0, Color.TRANSPARENT, 4)
	check(custom_radius.corner_radius_top_left == 4 and custom_radius.corner_radius_bottom_right == 4,
		"explicit radius override is respected")


func test_make_theme_and_apply_define_sharp_standard_controls() -> void:
	var theme := UiTheme.make_theme(18)
	check(theme.default_font_size == 18, "make_theme sets default_font_size")
	var defaults := ThemeDB.get_default_theme()
	for type_name: String in STANDARD_TYPES:
		var checked_any := false
		for style_name: String in defaults.get_stylebox_list(type_name):
			var default_sb := defaults.get_stylebox(style_name, type_name)
			if not default_sb is StyleBoxFlat:
				continue
			checked_any = true
			check(theme.has_stylebox(style_name, type_name),
				"theme overrides rounded default %s/%s" % [type_name, style_name])
			if theme.has_stylebox(style_name, type_name):
				var sb := theme.get_stylebox(style_name, type_name)
				check(sb is StyleBoxFlat, "%s/%s is StyleBoxFlat" % [type_name, style_name])
				if sb is StyleBoxFlat:
					_check_sharp(sb as StyleBoxFlat, "%s/%s" % [type_name, style_name])
		check(checked_any, "verified StyleBoxFlat entries for " + type_name)

	var panel := PanelContainer.new()
	var applied := UiTheme.apply(panel, 20)
	check(panel.theme == applied and applied.default_font_size == 20, "apply attaches theme and font size")
	panel.free()
