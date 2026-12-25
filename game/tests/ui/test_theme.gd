extends "res://tests/case.gd"

const UiTheme = preload("res://core/ui/theme.gd")
const SessionState = preload("res://core/session.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const Comfort = preload("res://core/settings/comfort.gd")
const AgentPalette = preload("res://core/interaction/agent_palette.gd")
const FloorPicker = preload("res://core/arrival/floor_picker.gd")
const HireCard = preload("res://core/interaction/hire_card.gd")
const DismissCard = preload("res://core/interaction/dismiss_card.gd")
const LeadUpdates = preload("res://core/interaction/lead_updates.gd")
const LeadNotice = preload("res://core/interaction/lead_notice.gd")
const AlertIndicator = preload("res://core/interaction/alert_indicator.gd")
const GazePrompt = preload("res://core/interaction/gaze_prompt.gd")
const SeatedPanel = preload("res://core/terminal/seated_panel.gd")
const GraphicsCard = preload("res://core/settings/graphics_card.gd")
const CardSurface = preload("res://core/cards/card_surface.gd")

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

	var tree := Engine.get_main_loop() as SceneTree
	var panel := PanelContainer.new()
	tree.root.add_child(panel)
	var applied := UiTheme.apply(panel, 20)
	check(panel.theme == applied and applied.default_font_size == 20, "apply attaches theme and font size")
	var cb := CheckBox.new()
	panel.add_child(cb)
	for state: String in ["normal", "pressed", "disabled", "hover", "hover_pressed"]:
		check(cb.get_theme_stylebox(state) is StyleBoxEmpty,
			"CheckBox/%s stays frameless instead of inheriting Button box" % state)
	panel.free()


func test_option_button_chevron_is_inset_without_crowding_text() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var screen := SubViewport.new()
	tree.root.add_child(screen)
	var panel := PanelContainer.new()
	screen.add_child(panel)
	UiTheme.apply(panel)
	var graphics := GraphicsCard.new()
	screen.add_child(graphics)
	var pickers: Array[Node] = graphics.find_children("*", "OptionButton", true, false)
	for direction: Control.LayoutDirection in [Control.LAYOUT_DIRECTION_LTR, Control.LAYOUT_DIRECTION_RTL]:
		var picker := OptionButton.new()
		picker.layout_direction = direction
		panel.add_child(picker)
		pickers.append(picker)
	check(pickers.size() == 5, "world, graphics preset and weather pickers plus both layouts checked")
	for node: Node in pickers:
		var picker := node as OptionButton
		var mirrored := picker.is_layout_rtl()
		var box := picker.get_theme_stylebox("normal_mirrored" if mirrored else "normal")
		var trailing := box.get_margin(SIDE_LEFT if mirrored else SIDE_RIGHT)
		check(picker.get_theme_constant("arrow_margin") == 14, "%s chevron sits 14px from its trailing edge" % picker.name)
		# Text stops at style margin + arrow + h_separation; the chevron ends 14px from the edge.
		check(trailing + picker.get_theme_constant("h_separation") >= 14 + 6, "%s text keeps clear of the chevron" % picker.name)
	screen.free()


func _check_object_styleboxes(obj: Object, label: String) -> void:
	for prop: Dictionary in obj.get_property_list():
		var prop_name := str(prop.name)
		if prop_name.is_empty():
			continue
		var value: Variant = obj.get(prop_name)
		if value is StyleBoxFlat:
			var flat: StyleBoxFlat = value
			_check_sharp(flat, "%s.%s" % [label, prop_name])


func _check_control_tree_sharp(root: Node, label: String) -> void:
	_check_object_styleboxes(root, label)
	var defaults := ThemeDB.get_default_theme()
	var nodes: Array[Node] = [root]
	nodes.append_array(root.find_children("*", "", true, false))
	for node: Node in nodes:
		if node is Control:
			var ctrl := node as Control
			var cls := ctrl.get_class()
			for style_name: String in defaults.get_stylebox_list(cls):
				var default_sb := defaults.get_stylebox(style_name, cls)
				if not default_sb is StyleBoxFlat:
					continue
				var resolved := ctrl.get_theme_stylebox(style_name)
				if resolved is StyleBoxFlat:
					_check_sharp(resolved as StyleBoxFlat, "%s/%s(%s).%s" % [label, ctrl.name, cls, style_name])
			if ctrl is OptionButton:
				var pop := (ctrl as OptionButton).get_popup()
				for style_name: String in ["panel", "hover"]:
					var sb := pop.get_theme_stylebox(style_name)
					if sb is StyleBoxFlat:
						_check_sharp(sb as StyleBoxFlat, "%s/%s.PopupMenu.%s" % [label, ctrl.name, style_name])
			elif ctrl is LineEdit:
				var menu := (ctrl as LineEdit).get_menu()
				for style_name: String in ["panel", "hover"]:
					var sb := menu.get_theme_stylebox(style_name)
					if sb is StyleBoxFlat:
						_check_sharp(sb as StyleBoxFlat, "%s/%s.Menu.%s" % [label, ctrl.name, style_name])


func _collect_gd_files(dir_path: String, out: PackedStringArray) -> void:
	for file: String in DirAccess.get_files_at(dir_path):
		if file.ends_with(".gd"):
			out.append(dir_path.path_join(file))
	for sub: String in DirAccess.get_directories_at(dir_path):
		_collect_gd_files(dir_path.path_join(sub), out)


func test_migrated_surfaces_have_zero_corner_radii() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var cfg_path := "user://theme-test-%d.cfg" % Time.get_ticks_usec()
	var session := SessionState.new()
	session.comfort = Comfort.new(cfg_path)
	session.reduced_motion = true
	tree.root.add_child(session)

	var screen := SubViewport.new()
	screen.size = Vector2i(1536, 864)
	session.add_child(screen)

	var binder := Binder.new()
	binder.set_process(false)
	screen.add_child(binder)
	screen.add_child(binder.board)
	screen.add_child(binder.rack)
	var station := Binder.Station.new()
	station.slot = Node3D.new()
	screen.add_child(station.slot)
	binder.stations.append(station)

	# 1. Floor picker
	var picker := FloorPicker.new()
	screen.add_child(picker)
	_check_control_tree_sharp(picker, "floor_picker")
	var palette := AgentPalette.new()
	screen.add_child(palette)
	_check_control_tree_sharp(palette, "agent_palette")

	# 2. Hire card
	var hire := HireCard.new()
	screen.add_child(hire)
	hire.setup(session, binder)
	_check_control_tree_sharp(hire, "hire_card")

	# 3. Dismiss card
	var dismiss := DismissCard.new()
	screen.add_child(dismiss)
	dismiss.setup(session, binder)
	_check_control_tree_sharp(dismiss, "dismiss_card")

	# 4. Lead notice (toast + badge + keycap)
	var updates := LeadUpdates.new()
	screen.add_child(updates)
	updates.setup(session)
	session.link.state = SessionState.Link.State.READY
	session.link.host_state = "connected"
	session.link.receive({"v":1, "type":"world.snapshot", "rev":1,
		"agents":{"a":{"key":"a", "attention":"working", "freshness":"live", "paneName":"Atlas", "machineId":"m1"}},
		"machines":{"m1":{"id":"m1", "name":"Studio", "state":"connected", "freshness":"live", "drive":true}}})
	var notice := LeadNotice.new()
	screen.add_child(notice)
	notice.setup(session, updates, binder)
	session.link.receive({"v":1, "type":"world.patch", "baseRev":1, "rev":2,
		"ops":[{"op":"put", "collection":"agents", "key":"a",
			"value":{"key":"a", "attention":"done", "freshness":"live", "paneName":"Atlas", "machineId":"m1"}}]})
	_check_control_tree_sharp(notice, "lead_notice_toast")
	notice.advance(LeadNotice.HOLD)
	_check_control_tree_sharp(notice, "lead_notice_badge")

	# 5. Alert indicator (arrow-only, no StyleBoxFlat panel or Target label)
	var camera := Camera3D.new()
	camera.position = Vector3(0.0, 1.35, 0.0)
	screen.add_child(camera)
	binder.seating.reconcile(session.mirror.agents)
	var desk := binder.desk_for_agent("a")
	if desk:
		desk.position = Vector3(-10.0, 0.0, 0.0)
	var indicator := AlertIndicator.new()
	screen.add_child(indicator)
	indicator.setup(session, binder, notice, camera)
	indicator.refresh(true)
	check(indicator.visible, "alert_indicator rendered for verification")
	var indicator_ctrl := indicator.get_node("Indicator") as Control
	check(indicator_ctrl.get_node_or_null("Target") == null, "alert_indicator has no Target label")
	for prop: Dictionary in indicator.get_property_list():
		check(not (indicator.get(str(prop.name)) is StyleBoxFlat),
			"alert_indicator has no StyleBoxFlat banner property: " + str(prop.name))
	_check_control_tree_sharp(indicator, "alert_indicator")

	# 6. Gaze prompt
	var prompt := GazePrompt.new()
	screen.add_child(prompt)
	prompt.aim(true, "Settings", KEY_E, true)
	_check_control_tree_sharp(prompt, "gaze_prompt")

	# 7. Seated panel
	var seated := SeatedPanel.new()
	screen.add_child(seated)
	seated.setup(session.terminal_view, 16)
	_check_control_tree_sharp(seated, "seated_panel")

	# 8. Graphics settings card
	var graphics := GraphicsCard.new()
	screen.add_child(graphics)
	_check_control_tree_sharp(graphics, "graphics_card")

	# 9. 3D reply card surface
	var surface := CardSurface.new()
	camera.add_child(surface)
	surface.build_surface()
	_check_control_tree_sharp(surface, "card_surface")

	session.free()
	if FileAccess.file_exists(cfg_path):
		DirAccess.remove_absolute(cfg_path)


func test_core_has_no_stray_rounded_radii_or_duplicate_themes() -> void:
	var files := PackedStringArray()
	_collect_gd_files("res://core", files)
	check(files.size() > 10, "scanned core GDScript files")
	var corner_re := RegEx.create_from_string(r"set_corner_radius_all\s*\(|corner_radius_(top|bottom)_(left|right)")
	var theme_re := RegEx.create_from_string(r"\bTheme\.new\s*\(")
	var box_re := RegEx.create_from_string(r"\bStyleBoxFlat\.new\s*\(")
	var palette_re := RegEx.create_from_string(r"const\s+Palette\s*=\s*preload\(|Picker\.(INK|BRASS|IVORY|RIM)\b")
	for path: String in files:
		if path == "res://core/ui/theme.gd":
			continue
		var source := FileAccess.get_file_as_string(path)
		check(corner_re.search(source) == null, "no stray corner radius override in " + path)
		check(theme_re.search(source) == null, "no duplicate Theme.new() in " + path)
		check(box_re.search(source) == null, "no raw StyleBoxFlat.new() outside UiTheme in " + path)
		check(palette_re.search(source) == null, "no floor_picker palette import in " + path)


func test_alert_indicator_arrow_fits_within_control_bounds_at_all_angles() -> void:
	for unit: float in [0.8, 1.0, 1.5]:
		var box_size := AlertIndicator.indicator_size(unit)
		var center := box_size * 0.5
		var safe_box := Rect2(Vector2.ZERO, box_size).grow(-2.0 * unit)
		for i in 32:
			var angle := TAU * float(i) / 32.0
			var dir := Vector2.from_angle(angle)
			var poly := AlertIndicator.arrow_polygon(box_size, dir, unit)
			check(poly.size() >= 3, "arrow polygon has sharp vertices")
			var tip_proj := (poly[0] - center).dot(dir)
			check(tip_proj > 0.0, "tip points along target direction at %.1f deg" % rad_to_deg(angle))
			for j in poly.size():
				var pt := poly[j]
				check(safe_box.has_point(pt),
					"vertex %d fits inside %.1fx control with outline margin at %.1f deg" % [j, unit, rad_to_deg(angle)])
				if j > 0:
					check((pt - center).dot(dir) < tip_proj,
						"tip leads all other vertices at %.1f deg" % rad_to_deg(angle))
