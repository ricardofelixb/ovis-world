extends RefCounted

const CORNER_RADIUS := 0

# Meridian UI palette.
const INK := Color("101c20")
const BRASS := Color("ffda92")
const IVORY := Color("fff3dc")
const RIM := Color("b48a57")

# Shared neutral, surface, and control tones.
const SURFACE := Color("142327")
const SURFACE_DEEP := Color("152428")
const INPUT := Color("20353a")
const INPUT_SUBTLE := Color("1a2d32")
const CONTROL := Color("253b40")
const CONTROL_HOVER := Color("314c52")
const CONTROL_PRESSED := Color("1c2f34")
const CONTROL_DISABLED := Color("182a2e")
const BORDER_MUTED := Color("536965")
const BORDER_SUBTLE := Color("435956")
const BORDER_DISABLED := Color("354845")
const MUTED := Color("a2b3b1")
const TEXT_SOFT := Color("c0d1ce")

# Translucent HUD surfaces and destructive accents.
const GLASS := Color("101922f5")
const GLASS_BORDER := Color("ffe2ab88")
const SHADOW := Color("03090f66")
const SCRIM := Color(0.01, 0.03, 0.05, 0.52)
const DANGER := Color("b85643")
const DANGER_HOVER := Color("cf6652")
const DANGER_BORDER := Color("df8a78")
const DANGER_DISABLED := Color("4a2e2a")
const DANGER_DISABLED_BORDER := Color("5a3b36")


static func box(
	bg: Color,
	border := Color.TRANSPARENT,
	pad := 0,
	border_width := 1,
	shadow := 0,
	shadow_color := Color.TRANSPARENT,
	radius := CORNER_RADIUS,
	shadow_offset := Vector2.ZERO,
) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	if border.a > 0.0 and border_width > 0:
		sb.set_border_width_all(border_width)
	sb.set_corner_radius_all(radius)
	if pad > 0:
		sb.set_content_margin_all(pad)
	if shadow > 0 or shadow_color.a > 0.0:
		sb.shadow_size = shadow
		sb.shadow_color = shadow_color
		sb.shadow_offset = shadow_offset
	return sb


static func _padded_box(
	bg: Color,
	border := Color.TRANSPARENT,
	pad_x := 8,
	pad_y := 6,
	border_width := 1,
	radius := CORNER_RADIUS,
) -> StyleBoxFlat:
	var sb := box(bg, border, 0, border_width, 0, Color.TRANSPARENT, radius)
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	return sb


static func _focus_box(border := BRASS, border_width := 1, pad := 4, radius := CORNER_RADIUS) -> StyleBoxFlat:
	var sb := box(Color.TRANSPARENT, border, pad, border_width, 0, Color.TRANSPARENT, radius)
	sb.draw_center = false
	return sb


static func make_theme(font_size := 16) -> Theme:
	var theme := Theme.new()
	theme.default_font_size = font_size

	var panel_sb := box(SURFACE, RIM, 0, 1)
	theme.set_stylebox("panel", "PanelContainer", panel_sb)
	theme.set_stylebox("panel", "Panel", panel_sb)

	var focus_sb := _focus_box(BRASS, 1, 4)

	var btn_normal := _padded_box(CONTROL, BORDER_MUTED, 10, 6)
	var btn_hover := _padded_box(CONTROL_HOVER, RIM, 10, 6)
	var btn_pressed := _padded_box(CONTROL_PRESSED, BRASS, 10, 6)
	var btn_disabled := _padded_box(CONTROL_DISABLED, BORDER_DISABLED, 10, 6)
	theme.set_stylebox("normal", "Button", btn_normal)
	theme.set_stylebox("hover", "Button", btn_hover)
	theme.set_stylebox("pressed", "Button", btn_pressed)
	theme.set_stylebox("disabled", "Button", btn_disabled)
	theme.set_stylebox("focus", "Button", focus_sb)
	theme.set_color("font_color", "Button", IVORY)
	theme.set_color("font_hover_color", "Button", IVORY)
	theme.set_color("font_pressed_color", "Button", BRASS)
	theme.set_color("font_focus_color", "Button", IVORY)
	theme.set_color("font_disabled_color", "Button", MUTED)

	var opt_normal := _padded_box(INPUT, BORDER_MUTED, 10, 6)
	theme.set_stylebox("normal", "OptionButton", opt_normal)
	theme.set_stylebox("hover", "OptionButton", btn_hover)
	theme.set_stylebox("pressed", "OptionButton", btn_pressed)
	theme.set_stylebox("disabled", "OptionButton", btn_disabled)
	theme.set_stylebox("focus", "OptionButton", focus_sb)
	theme.set_stylebox("normal_mirrored", "OptionButton", opt_normal)
	theme.set_stylebox("hover_mirrored", "OptionButton", btn_hover)
	theme.set_stylebox("pressed_mirrored", "OptionButton", btn_pressed)
	theme.set_stylebox("disabled_mirrored", "OptionButton", btn_disabled)
	theme.set_color("font_color", "OptionButton", IVORY)
	theme.set_color("font_hover_color", "OptionButton", IVORY)
	theme.set_color("font_pressed_color", "OptionButton", BRASS)
	theme.set_color("font_focus_color", "OptionButton", IVORY)
	theme.set_color("font_disabled_color", "OptionButton", TEXT_SOFT)
	# Inset the chevron from the trailing edge; h_separation keeps clipped text clear of it.
	theme.set_constant("arrow_margin", "OptionButton", 14)
	theme.set_constant("h_separation", "OptionButton", 12)

	theme.set_stylebox("panel", "PopupMenu", box(INK, RIM, 4, 1))
	theme.set_stylebox("hover", "PopupMenu", _padded_box(CONTROL_HOVER, RIM, 8, 4))
	theme.set_color("font_color", "PopupMenu", IVORY)
	theme.set_color("font_hover_color", "PopupMenu", IVORY)
	theme.set_color("font_disabled_color", "PopupMenu", MUTED)

	theme.set_stylebox("normal", "LineEdit", _padded_box(INPUT, BORDER_MUTED, 8, 6))
	theme.set_stylebox("read_only", "LineEdit", _padded_box(CONTROL_DISABLED, BORDER_DISABLED, 8, 6))
	theme.set_stylebox("focus", "LineEdit", focus_sb)
	theme.set_color("font_color", "LineEdit", IVORY)
	theme.set_color("font_placeholder_color", "LineEdit", MUTED)
	theme.set_color("caret_color", "LineEdit", BRASS)
	theme.set_color("selection_color", "LineEdit", Color(BRASS, 0.28))

	var list_selected := _padded_box(BRASS, RIM, 6, 4)
	var list_selected_focus := _padded_box(BRASS, IVORY, 6, 4)
	theme.set_stylebox("panel", "ItemList", box(SURFACE_DEEP, BORDER_MUTED, 6, 1))
	theme.set_stylebox("focus", "ItemList", focus_sb)
	theme.set_stylebox("hovered", "ItemList", _padded_box(CONTROL_HOVER, Color.TRANSPARENT, 6, 4))
	theme.set_stylebox("selected", "ItemList", list_selected)
	theme.set_stylebox("selected_focus", "ItemList", list_selected_focus)
	theme.set_stylebox("hovered_selected", "ItemList", list_selected_focus)
	theme.set_stylebox("hovered_selected_focus", "ItemList", list_selected_focus)
	theme.set_stylebox("disabled", "ItemList", _padded_box(CONTROL_DISABLED, Color.TRANSPARENT, 6, 4))
	theme.set_stylebox("disabled_hovered", "ItemList", _padded_box(CONTROL_DISABLED, BORDER_DISABLED, 6, 4))
	theme.set_stylebox("cursor", "ItemList", focus_sb)
	theme.set_stylebox("cursor_unfocused", "ItemList", _focus_box(BORDER_MUTED, 1, 4))
	theme.set_color("font_color", "ItemList", IVORY)
	theme.set_color("font_hovered_color", "ItemList", IVORY)
	theme.set_color("font_selected_color", "ItemList", INK)
	theme.set_color("font_hovered_selected_color", "ItemList", INK)

	var empty_cb := StyleBoxEmpty.new()
	empty_cb.set_content_margin_all(4)
	theme.set_stylebox("normal", "CheckBox", empty_cb)
	theme.set_stylebox("pressed", "CheckBox", empty_cb)
	theme.set_stylebox("disabled", "CheckBox", empty_cb)
	theme.set_stylebox("hover", "CheckBox", empty_cb)
	theme.set_stylebox("hover_pressed", "CheckBox", empty_cb)
	theme.set_stylebox("focus", "CheckBox", focus_sb)
	theme.set_color("font_color", "CheckBox", IVORY)
	theme.set_color("font_hover_color", "CheckBox", IVORY)
	theme.set_color("font_pressed_color", "CheckBox", IVORY)
	theme.set_color("font_hover_pressed_color", "CheckBox", IVORY)
	theme.set_color("font_focus_color", "CheckBox", IVORY)
	theme.set_color("font_disabled_color", "CheckBox", MUTED)

	theme.set_stylebox("slider", "HSlider", _padded_box(SURFACE_DEEP, BORDER_MUTED, 4, 4))
	theme.set_stylebox("grabber_area", "HSlider", _padded_box(RIM, Color.TRANSPARENT, 4, 4))
	theme.set_stylebox("grabber_area_highlight", "HSlider", _padded_box(BRASS, Color.TRANSPARENT, 4, 4))

	theme.set_stylebox("background", "ProgressBar", _padded_box(SURFACE_DEEP, BORDER_MUTED, 4, 4))
	theme.set_stylebox("fill", "ProgressBar", _padded_box(BRASS, Color.TRANSPARENT, 4, 4))

	var grabber := box(BORDER_MUTED, Color.TRANSPARENT, 4)
	var grabber_hi := box(RIM, Color.TRANSPARENT, 4)
	var grabber_pressed := box(BRASS, Color.TRANSPARENT, 4)
	theme.set_stylebox("scroll", "VScrollBar", _padded_box(SURFACE_DEEP, Color.TRANSPARENT, 4, 0))
	theme.set_stylebox("scroll_focus", "VScrollBar", focus_sb)
	theme.set_stylebox("grabber", "VScrollBar", grabber)
	theme.set_stylebox("grabber_highlight", "VScrollBar", grabber_hi)
	theme.set_stylebox("grabber_pressed", "VScrollBar", grabber_pressed)

	theme.set_stylebox("scroll", "HScrollBar", _padded_box(SURFACE_DEEP, Color.TRANSPARENT, 0, 4))
	theme.set_stylebox("scroll_focus", "HScrollBar", focus_sb)
	theme.set_stylebox("grabber", "HScrollBar", grabber)
	theme.set_stylebox("grabber_highlight", "HScrollBar", grabber_hi)
	theme.set_stylebox("grabber_pressed", "HScrollBar", grabber_pressed)

	theme.set_stylebox("panel", "TooltipPanel", _padded_box(INK, RIM, 8, 4))
	theme.set_stylebox("focus", "Label", focus_sb)
	theme.set_stylebox("focus", "ScrollContainer", focus_sb)
	return theme


static func apply(control: Control, font_size := 16) -> Theme:
	var theme := make_theme(font_size)
	control.theme = theme
	return theme
