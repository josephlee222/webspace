extends GutTest
## The kit's tokens (0.4.0 M26.1-M26.6): one spacing scale, six radii, five
## tones and the text roles, in every scheme.

const SCHEMES := [UiTokens.Scheme.DARK, UiTokens.Scheme.LIGHT, UiTokens.Scheme.HIGH_CONTRAST]
const RADII := [
	UiTokens.RADIUS_XS, UiTokens.RADIUS_SM, UiTokens.RADIUS_MD, UiTokens.RADIUS_LG, UiTokens.RADIUS_XL,
	UiTokens.RADIUS_FULL,
]


func test_every_step_is_a_box_and_padding_in_every_scheme() -> void:
	for scheme: UiTokens.Scheme in SCHEMES:
		var theme := ThemeBuilder.for_scheme(scheme)
		for step: StringName in UiTokens.STEPS:
			var d: int = UiTokens.STEPS[step]
			for kind in [&"VBox", &"HBox"]:
				assert_eq(theme.get_constant(&"separation", UiTokens.step_type(step, kind)), d, "%s %s" % [kind, step])
			assert_eq(theme.get_constant(&"h_separation", UiTokens.step_type(step, &"HFlow")), d, "HFlow %s" % step)
			assert_eq(theme.get_constant(&"v_separation", UiTokens.step_type(step, &"Grid")), d, "Grid %s" % step)
			assert_eq(theme.get_constant(&"margin_top", UiTokens.step_type(step, &"Pad")), d, "Pad %s" % step)


func test_steps_are_the_four_dp_scale() -> void:
	var values: Array = UiTokens.STEPS.values()
	assert_eq(values, [0, 2, 4, 8, 12, 16, 20, 24, 32, 40])
	assert_eq(UiTokens.step_type(&"2xl", &"Pad"), &"Pad2xl")
	assert_eq(UiTokens.step_type(&"md", &"VBox"), &"VBoxMd")


func test_b_helpers_take_steps() -> void:
	var col := B.vbox(&"md")
	var row := B.hbox(&"xs")
	var pad := B.pad(&"lg")
	var wrap := B.wrap_row(&"sm")
	var plain := B.vbox()
	assert_eq(col.theme_type_variation, &"VBoxMd")
	assert_eq(row.theme_type_variation, &"HBoxXs")
	assert_eq(pad.theme_type_variation, &"PadLg")
	assert_eq(wrap.theme_type_variation, &"HBoxSm")
	assert_eq(plain.theme_type_variation, &"", "the theme's own 8 dp")
	var box := BoxContainer.new()
	assert_eq(B.spacing(box, &"lg").theme_type_variation, &"HBoxLg", "a box that may turn takes the row's")
	for c: Node in [col, row, pad, wrap, plain, box]:
		c.free()


func test_radii_are_on_the_scale() -> void:
	assert_eq(RADII.slice(0, 5), [4, 8, 12, 16, 20])
	var theme := ThemeBuilder.for_scheme()
	for type in theme.get_type_list():
		for name in theme.get_stylebox_list(type):
			var box := theme.get_stylebox(name, type) as StyleBoxFlat
			if box == null:
				continue
			for corner in [CORNER_TOP_LEFT, CORNER_TOP_RIGHT, CORNER_BOTTOM_RIGHT, CORNER_BOTTOM_LEFT]:
				var r := box.get_corner_radius(corner)
				assert_true(r == 0 or r in RADII, "%s/%s corner radius %d is on the scale" % [type, name, r])


func test_every_tone_has_every_part_and_reads() -> void:
	for scheme: UiTokens.Scheme in SCHEMES:
		var p := UiTokens.palette(scheme)
		for tone: StringName in UiTokens.TONES:
			for part: StringName in UiTokens.TONE_PARTS:
				assert_true(p.has(UiTokens.tone_key(tone, part)), "%s %s, scheme %d" % [tone, part, scheme])
			var fill: Color = p[UiTokens.tone_key(tone, &"fill")]
			var soft: Color = p[UiTokens.tone_key(tone, &"soft")]
			var what := "%s, scheme %d" % [tone, scheme]
			assert_gte(UiTokens.contrast(p[UiTokens.tone_key(tone, &"on_soft")], soft), 4.5, "text on soft " + what)
			assert_gte(UiTokens.contrast(p[UiTokens.tone_key(tone, &"text")], p[&"bg"]), 4.5, "text on page " + what)
			assert_gte(UiTokens.contrast(p[UiTokens.tone_key(tone, &"on_fill")], fill), 4.5, "text on fill " + what)
			assert_gte(UiTokens.contrast(fill, p[&"bg"]), 3.0, "fill on page " + what)


func test_a_space_accent_recolours_the_accent_tone() -> void:
	var p := UiTokens.with_accent(UiTokens.palette(), Color("ff8a3d"))
	assert_eq(p[UiTokens.tone_key(&"accent", &"fill")], Color("ff8a3d"))
	assert_gte(UiTokens.contrast(p[UiTokens.tone_key(&"accent", &"on_soft")], p[UiTokens.tone_key(&"accent", &"soft")]), 4.5)


func test_ui_tone_reads_the_theme() -> void:
	assert_eq(Ui.tone(&"good"), Ui.color(&"good_fill"))
	assert_eq(Ui.tone(&"danger", &"soft"), Ui.color(&"danger_soft"))


func test_every_text_role_and_tone_is_a_variation() -> void:
	for scheme: UiTokens.Scheme in SCHEMES:
		var theme := ThemeBuilder.for_scheme(scheme)
		for role: StringName in UiTokens.TEXT_ROLES:
			for tone: StringName in UiTokens.TONES:
				var type := UiTokens.text_type(role, tone)
				if type == &"":
					continue
				assert_eq(theme.get_type_variation_base(type), &"Label", "%s is a Label variation" % type)
				assert_eq(theme.get_font_size(&"font_size", type), UiTokens.TEXT_ROLES[role][0], "%s size" % type)
		for role: StringName in UiTokens.OUTLINED_ROLES:
			var outlined := UiTokens.text_type(role, &"neutral", true)
			assert_gt(theme.get_constant(&"outline_size", outlined), 0, "%s has an outline" % outlined)


func test_text_makes_roles_and_tones() -> void:
	var l := Text.make("Saved", &"caption", &"good")
	assert_eq(l.theme_type_variation, &"CaptionGoodLabel")
	var w := Text.wrapped("Broken", &"small", &"danger")
	assert_eq(w.theme_type_variation, &"SmallDangerLabel")
	assert_eq(w.autowrap_mode, TextServer.AUTOWRAP_WORD_SMART)
	var o := Text.outlined("Hint", &"caption")
	assert_eq(o.theme_type_variation, &"OutlinedCaptionLabel")
	var b := Text.make("Plain")
	assert_eq(b.theme_type_variation, &"", "body text in neutral is the plain Label")
	Text.style(b, &"heading")
	assert_eq(b.theme_type_variation, &"HeadingLabel")
	for c: Node in [l, w, o, b]:
		c.free()


func test_controls_take_tones() -> void:
	var chip := StatusChip.make("Offline")
	var disc := IconDisc.of(&"check", &"good")
	var icon := IconImage.of(&"star", 24.0, &"accent")
	var banner := Banner.make(&"danger", "Broken")
	add_child_autofree(chip)
	add_child_autofree(disc)
	add_child_autofree(icon)
	add_child_autofree(banner)
	assert_eq(chip.tone, &"neutral", "the default chip is neutral")
	assert_eq(disc.tint, Ui.tone(&"good", &"soft"))
	assert_eq(disc.fallback_icon_color, Ui.tone(&"good", &"text"))
	assert_eq(icon.modulate, Ui.tone(&"accent", &"text"))
	assert_eq(banner.theme_type_variation, &"BannerDanger")
	var d := Dialog.make("Remove?", "")
	add_child_autofree(d)
	assert_eq(d.add_action(&"go", "Remove", &"danger").theme_type_variation, &"FilledDangerButton")
	assert_eq(d.add_action(&"no", "Keep").theme_type_variation, &"", "neutral is the plain button")


func test_no_names_from_before_the_step_scale() -> void:
	# Views are linted (UiLint old_step_name); this covers the kit and the
	# rest of the app too, where a stale name silently falls back to 8 dp.
	var re := RegEx.create_from_string(UiLint.RULES["old_step_name"])
	var found := []
	for root: String in ["res://ui", "res://screens", "res://hud", "res://app", "res://creator", "res://runtime"]:
		for path in UiLint._scripts(root):
			if path.ends_with("ui_lint.gd") or path.ends_with("ui/tokens.gd"):  # the pane format keeps xxl
				continue
			var lines := FileAccess.get_file_as_string(path).split("\n")
			for i in lines.size():
				var code := lines[i].get_slice("#", 0)
				if re.search(code):
					found.append("%s:%d" % [path, i + 1])
	assert_eq(found, [], "old spacing names (tools/ui_codemod.py steps)")


func test_text_helpers_use_the_type_scale() -> void:
	var theme := ThemeDB.get_project_theme()
	assert_eq(Text.title("a").theme_type_variation, &"TitleLabel")
	assert_eq(Text.heading("a").theme_type_variation, &"HeadingLabel")
	assert_eq(Text.caption("a").theme_type_variation, &"CaptionLabel")
	assert_eq(Text.muted("a").theme_type_variation, &"SmallLabel")
	assert_eq(Text.danger("a").theme_type_variation, &"SmallDangerLabel")
	assert_eq(Text.mono("a").theme_type_variation, &"MonoLabel")
	assert_eq(Text.body("a", true).theme_type_variation, &"OutlinedBodyLabel")
	assert_eq(theme.get_font_size(&"font_size", &"TitleLabel"), UiTokens.TYPE_TITLE)
	assert_eq(theme.get_font_size(&"font_size", &"CaptionLabel"), UiTokens.TYPE_CAPTION)
	assert_gt(theme.get_constant(&"outline_size", &"OutlinedBodyLabel"), 0)
	var l := Text.line("A long title")
	assert_eq(l.text_overrun_behavior, TextServer.OVERRUN_TRIM_ELLIPSIS)
