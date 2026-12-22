extends GutTest
## The kit's theme: the generated theme file, every scheme's contrast, a
## space's accent colour, UI size, and views that set no overrides.

const KIT := ["IconButton", "Card", "Sheet", "MessageCard", "SliderRow", "ToggleRow", "SegmentedRow"]

## Theme overrides each shell script may still set (dynamic colours and
## sizes that depend on the layout). Lower a number when you remove one;
## a new override should be a theme variation or a kit control instead.
const OVERRIDES_ALLOWED := {}


func after_each() -> void:
	Ui.set_ui_scale(1.0)
	Ui.set_scheme(UiTokens.Scheme.DARK)
	Ui.set_space_accent(Color(0, 0, 0, 0))


func _make(kit: String) -> Control:
	match kit:
		"IconButton":
			return IconButton.make(&"star", "Bookmark")
		"Card":
			return Card.new()
		"Sheet":
			var s := Sheet.new()
			s.title = "Chat"
			return s
		"MessageCard":
			var t := MessageCard.new()
			t.label.text = "Bookmark added"
			return t
		"SliderRow":
			return SliderRow.new("Render scale", 0.5, 1.0, 0.05, 0.8)
		"ToggleRow":
			return ToggleRow.new("Show frame rate", true, "Top left corner")
		"SegmentedRow":
			return SegmentedRow.new("Graphics", PackedStringArray(["Low", "Medium", "High"]), 1)
	return null


func _host() -> Control:
	var host := Control.new()
	host.size = Vector2(1280, 720)
	add_child_autofree(host)
	return host


func _scripts(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	for d in DirAccess.get_directories_at(dir):
		out.append_array(_scripts(dir.path_join(d)))
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
	return out


## Differences of `b` from `a` (items in a that b lacks or styles differently).
func _diff(a: Theme, b: Theme) -> PackedStringArray:
	var out := PackedStringArray()
	if a.default_font_size != b.default_font_size:
		out.append("default_font_size")
	for type in a.get_type_list():
		if a.get_type_variation_base(type) != b.get_type_variation_base(type):
			out.append("variation %s" % type)
		for n in a.get_color_list(type):
			if not b.has_color(n, type) or not a.get_color(n, type).is_equal_approx(b.get_color(n, type)):
				out.append("color %s/%s" % [type, n])
		for n in a.get_constant_list(type):
			if not b.has_constant(n, type) or a.get_constant(n, type) != b.get_constant(n, type):
				out.append("constant %s/%s" % [type, n])
		for n in a.get_font_size_list(type):
			if not b.has_font_size(n, type) or a.get_font_size(n, type) != b.get_font_size(n, type):
				out.append("font size %s/%s" % [type, n])
		for n in a.get_font_list(type):
			if not b.has_font(n, type):
				out.append("font %s/%s" % [type, n])
		for n in a.get_stylebox_list(type):
			if not b.has_stylebox(n, type):
				out.append("stylebox %s/%s missing" % [type, n])
			elif not _same_box(a.get_stylebox(n, type), b.get_stylebox(n, type)):
				out.append("stylebox %s/%s" % [type, n])
	return out


func _same_box(x: StyleBox, y: StyleBox) -> bool:
	if x.get_class() != y.get_class():
		return false
	for p in x.get_property_list():
		if not (p.usage & PROPERTY_USAGE_STORAGE) or String(p.name).begins_with("resource") or p.name == "script":
			continue
		var u: Variant = x.get(p.name)
		var v: Variant = y.get(p.name)
		if u is Color or u is Vector2:
			if not u.is_equal_approx(v):
				return false
		elif u is float:
			if not is_equal_approx(u, v):
				return false
		elif u != v:
			return false
	return true


func test_project_theme_is_the_kit_theme() -> void:
	var theme := ThemeDB.get_project_theme()
	assert_not_null(theme)
	assert_eq(theme.resource_path, Ui.THEME_PATH)
	assert_true(theme.default_font is FontVariation, "Varela Round with system fallbacks")
	assert_false((theme.default_font as FontVariation).fallbacks.is_empty(), "fallback for scripts Varela lacks")
	assert_true(Ui.color(&"accent").is_equal_approx(Color.html("#5B9CFF")), "palette from the theme")


## Browsers have no system fonts: a character neither of the app's own two fonts
## has is blank there.
func test_the_apps_own_fonts_have_every_character_of_its_texts() -> void:
	var own: Array[Font] = [load(ThemeBuilder.FONT_PATH), load(ThemeBuilder.SYMBOLS_PATH)]
	var texts := FileAccess.get_file_as_string("res://i18n/messages.pot")
	assert_gt(texts.length(), 1000)
	# Stars and marks that spaces' boards and scores use too.
	texts += "★☆●○✓✗←↑→↓▲▼♥"
	var missing := {}
	for c in texts:
		var code := c.unicode_at(0)
		if code >= 32 and not own.any(func(f: Font) -> bool: return f.has_char(code)):
			missing[c] = true
	assert_eq(missing.keys(), [], "add them to Symbols.ttf (VERSIONS.md) or use an icon")


func test_every_kit_control_instances_with_the_theme_and_a_touch_size() -> void:
	var host := _host()
	for kit in KIT:
		var c := _make(kit)
		assert_not_null(c, kit)
		host.add_child(c)
		c.visible = true
		await wait_process_frames(1)
		var min_size := c.get_combined_minimum_size()
		assert_gt(c.get_theme_default_font_size(), 0, kit)
		if kit in ["IconButton"]:
			assert_gte(min_size.x, Ui.MIN_TOUCH - 0.5, kit + " width")
		if kit not in ["Card", "MessageCard"]:
			assert_gte(min_size.y, Ui.MIN_TOUCH - 0.5, kit + " height")
	var seg := host.get_children().filter(func(n: Node) -> bool: return n is SegmentedRow)[0] as SegmentedRow
	for b in seg.buttons:
		assert_gte(b.get_combined_minimum_size().y, Ui.MIN_TOUCH - 0.5, "segment button")
	var toggle := host.get_children().filter(func(n: Node) -> bool: return n is ToggleRow)[0] as ToggleRow
	assert_gte(toggle.check.get_combined_minimum_size().x, Ui.MIN_TOUCH - 0.5, "switch")


func test_ui_size_scales_the_theme() -> void:
	var theme := ThemeDB.get_project_theme()
	var base_font := theme.default_font_size
	var base_margin := theme.get_stylebox(&"normal", &"Button").get_content_margin(SIDE_LEFT)
	var base_radius := (theme.get_stylebox(&"panel", &"Card") as StyleBoxFlat).corner_radius_top_left
	for s in [0.8, 1.25, 1.5]:
		Ui.set_ui_scale(s)
		assert_eq(theme.default_font_size, roundi(base_font * s), "font size at %s" % s)
		assert_eq(theme.get_stylebox(&"normal", &"Button").get_content_margin(SIDE_LEFT), roundf(base_margin * s), "margin at %s" % s)
		assert_eq((theme.get_stylebox(&"panel", &"Card") as StyleBoxFlat).corner_radius_top_left, roundi(base_radius * s), "radius at %s" % s)
	Ui.set_ui_scale(1.0)
	assert_eq(theme.default_font_size, base_font, "back to 1.0 restores the theme exactly")
	Ui.set_ui_scale(3.0)
	assert_eq(Ui.ui_scale, Ui.MAX_SCALE, "clamped")


func test_ui_size_lays_out_without_errors() -> void:
	var host := _host()
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	host.add_child(box)
	for kit in KIT:
		if kit in ["Sheet", "MessageCard"]:
			continue
		box.add_child(_make(kit))
	await wait_process_frames(1)
	var heights := {}
	for s in [0.8, 1.0, 1.5]:
		Ui.set_ui_scale(s)
		await wait_process_frames(2)
		heights[s] = box.get_combined_minimum_size().y
		for c in box.get_children():
			var r := (c as Control).get_rect()
			assert_true(r.size.x >= 0 and r.size.y >= 0, "%s has a valid size at %s" % [c.get_class(), s])
			assert_true(r.position.y >= 0.0, "laid out in order at %s" % s)
	assert_lt(heights[0.8], heights[1.0], "smaller UI size, shorter column")
	assert_lt(heights[1.0], heights[1.5], "larger UI size, taller column")
	var b := box.get_child(0) as IconButton
	assert_almost_eq(b.custom_minimum_size.x, Ui.MIN_TOUCH * 1.5, 0.5, "icon buttons follow the UI size")


func test_theme_file_is_the_builders_dark_theme() -> void:
	var saved := ResourceLoader.load(Ui.THEME_PATH, "", ResourceLoader.CACHE_MODE_IGNORE) as Theme
	var built := ThemeBuilder.for_scheme(UiTokens.Scheme.DARK)
	var diffs := _diff(built, saved) + _diff(saved, built)
	assert_eq(diffs, PackedStringArray(),
		"theme.tres is generated: change UiTokens or ThemeBuilder and run python tools/build.py theme")


func test_every_scheme_styles_the_same_items() -> void:
	var dark := ThemeBuilder.for_scheme(UiTokens.Scheme.DARK)
	for scheme in [UiTokens.Scheme.LIGHT, UiTokens.Scheme.HIGH_CONTRAST]:
		var other := ThemeBuilder.for_scheme(scheme)
		for type in dark.get_type_list():
			assert_eq(other.get_stylebox_list(type), dark.get_stylebox_list(type), "%s styleboxes in %s" % [type, scheme])
			assert_eq(other.get_color_list(type), dark.get_color_list(type), "%s colours in %s" % [type, scheme])
			assert_eq(other.get_type_variation_base(type), dark.get_type_variation_base(type), type)


func test_every_scheme_is_readable() -> void:
	for scheme in UiTokens.Scheme.values():
		var p := UiTokens.palette(scheme)
		for bg: StringName in [&"bg", &"surface", &"sheet"]:
			assert_gte(UiTokens.contrast(p[&"text"], p[bg]), 7.0, "text on %s, scheme %d" % [bg, scheme])
			assert_gte(UiTokens.contrast(p[&"muted"], p[bg]), 4.5, "muted text on %s, scheme %d" % [bg, scheme])
		assert_gte(UiTokens.contrast(p[&"on_accent"], p[&"accent"]), 4.5, "button label, scheme %d" % scheme)
		assert_gte(UiTokens.contrast(p[&"danger"], p[&"sheet"]), 3.0, "danger, scheme %d" % scheme)
		assert_gte(UiTokens.contrast(p[&"link"], p[&"raised"]), 3.0, "snackbar action, scheme %d" % scheme)
		assert_gte(UiTokens.contrast(p[&"text"], p[&"raised"]), 4.5, "snackbar text, scheme %d" % scheme)
	var hc := ThemeBuilder.for_scheme(UiTokens.Scheme.HIGH_CONTRAST)
	assert_gt((hc.get_stylebox(&"normal", &"Button") as StyleBoxFlat).border_width_left, 0, "high contrast outlines buttons")


func test_space_accent_is_checked_for_contrast() -> void:
	var dark := UiTokens.palette()
	var pink := UiTokens.with_accent(dark, Color("ff5fa2"))
	assert_eq(pink[&"accent"], Color("ff5fa2"), "a readable accent is used")
	assert_eq(pink[&"on_accent"], Color.BLACK, "with a label colour that reads on it")
	var murky := UiTokens.with_accent(dark, Color("1b2333"))
	assert_eq(murky[&"accent"], dark[&"accent"], "an accent lost in the page is ignored")
	Ui.set_space_accent(Color("ff5fa2"))
	assert_eq(Ui.color(&"accent"), Color("ff5fa2"), "the space's accent styles the UI")
	Ui.set_space_colors(false)
	assert_eq(Ui.color(&"accent"), dark[&"accent"], "Settings can turn space colours off")
	Ui.set_space_colors(true)
	Ui.set_space_accent(Color(0, 0, 0, 0))
	assert_eq(Ui.color(&"accent"), dark[&"accent"], "leaving the space restores the accent")


func test_manifest_accent_is_parsed() -> void:
	var json := '{"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"environment":{"accent":"#FF5FA2"}}'
	var r := WebspaceManifest.parse(json.to_utf8_buffer(), "https://a.example/space.json")
	assert_true(r.ok, r.get("message", ""))
	assert_eq(r.manifest.accent, "#ff5fa2", "environment.accent, lower case")
	var none := WebspaceManifest.parse('{"format":"webspace/1","title":"T","scene":{"url":"s.glb"}}'.to_utf8_buffer(),
		"https://a.example/space.json")
	assert_eq(none.manifest.accent, "", "no accent: the app's own")


func test_switching_schemes_restyles_and_restores() -> void:
	var theme := ThemeDB.get_project_theme()
	var dark_bg := Ui.color(&"bg")
	var radius := (theme.get_stylebox(&"panel", &"Card") as StyleBoxFlat).corner_radius_top_left
	Ui.set_ui_scale(1.5)
	Ui.set_scheme(UiTokens.Scheme.LIGHT)
	assert_eq(Ui.color(&"bg"), UiTokens.palette(UiTokens.Scheme.LIGHT)[&"bg"], "light page colour")
	assert_eq((theme.get_stylebox(&"panel", &"Card") as StyleBoxFlat).corner_radius_top_left, roundi(radius * 1.5),
		"the UI size still applies")
	Ui.set_scheme(UiTokens.Scheme.DARK)
	Ui.set_ui_scale(1.0)
	assert_eq(Ui.color(&"bg"), dark_bg)
	assert_eq(_diff(theme, ResourceLoader.load(Ui.THEME_PATH, "", ResourceLoader.CACHE_MODE_IGNORE)), PackedStringArray(),
		"back to dark at 1.0 is the theme file exactly")


## Screens style through the theme and the kit, not per-screen overrides.
func test_no_new_theme_overrides_in_views() -> void:
	var re := RegEx.create_from_string("add_theme_[a-z_]+_override\\(")
	var found := {}
	for path in _scripts("res://screens") + _scripts("res://hud"):
		var n := re.search_all(FileAccess.get_file_as_string(path)).size()
		if n > 0:
			found[path] = n
	for path: String in found:
		assert_true(OVERRIDES_ALLOWED.has(path),
			"%s adds theme overrides: use a theme variation or a kit control" % path)
		assert_lte(found[path], OVERRIDES_ALLOWED.get(path, 0),
			"%s has %d theme overrides, %d allowed" % [path, found[path], OVERRIDES_ALLOWED.get(path, 0)])
	for path: String in OVERRIDES_ALLOWED:
		assert_true(found.get(path, 0) >= OVERRIDES_ALLOWED[path],
			"%s has fewer overrides now: lower OVERRIDES_ALLOWED to %d" % [path, found.get(path, 0)])
	if found.is_empty():
		pass_test("no screen sets theme overrides")


## Panels over the 3D world are dark in every theme, so what is inside must
## be light in every theme (the light theme's icons were 1.8:1 there).
func test_controls_on_a_world_panel_read_in_every_scheme() -> void:
	var icon := IconButton.make(&"star", "Star")
	var text := Text.make("0.0 m", &"small")
	var panel: WorldPanel = add_child_autofree(WorldPanel.around(B.hbox(&"xs", [icon, text])))
	for scheme: UiTokens.Scheme in [UiTokens.Scheme.LIGHT, UiTokens.Scheme.HIGH_CONTRAST, UiTokens.Scheme.DARK]:
		Ui.set_scheme(scheme)
		var scrim := (panel.get_theme_stylebox(&"panel") as StyleBoxFlat).bg_color
		for ink: Color in [icon.get_theme_color(&"icon_normal_color"), text.get_theme_color(&"font_color")]:
			assert_gte(UiTokens.contrast(ink, Color(scrim, 1.0)), 4.5, "scheme %d" % scheme)


func test_a_world_panel_follows_the_ui_size_and_the_space_accent() -> void:
	Ui.set_scheme(UiTokens.Scheme.LIGHT)
	var text := Text.make("0.0 m", &"small")
	var panel: WorldPanel = add_child_autofree(WorldPanel.around(text))
	var before := text.get_theme_font_size(&"font_size")
	Ui.set_ui_scale(1.5)
	assert_almost_eq(float(text.get_theme_font_size(&"font_size")), before * 1.5, 1.0)
	var plain := panel.get_theme_color(&"accent", &"Palette")
	Ui.set_space_accent(Color("d0416b"))
	assert_ne(panel.get_theme_color(&"accent", &"Palette"), plain)


## Godot's own knob is white, on the light theme's white pages.
func test_the_slider_knob_has_an_accent_ring() -> void:
	for scheme: UiTokens.Scheme in [UiTokens.Scheme.LIGHT, UiTokens.Scheme.DARK]:
		Ui.set_scheme(scheme)
		var slider: HSlider = add_child_autofree(HSlider.new())
		var knob := slider.get_theme_icon(&"grabber")
		assert_eq(Vector2(knob.get_size()), Vector2(18, 18))
		# Its colours, averaged: white pulled towards the accent.
		var img := knob.get_image()
		img.resize(1, 1, Image.INTERPOLATE_LANCZOS)
		var mean := img.get_pixel(0, 0)
		assert_lt(mean.r, 0.97, "not a plain white disc")
		assert_gt(mean.b, mean.r, "tinted by the blue accent")


## Each was hard to read in the light theme: Godot's own near-white for text
## that can't be edited, and link blue on a danger banner's pink.
func test_read_only_fields_and_banner_actions_read_in_every_scheme() -> void:
	var field: TextField = add_child_autofree(TextField.new())
	field.read_only = true
	for scheme: UiTokens.Scheme in UiTokens.Scheme.values():
		Ui.set_scheme(scheme)
		var box := field.edit.get_theme_stylebox(&"read_only") as StyleBoxFlat
		assert_gte(UiTokens.contrast(field.edit.get_theme_color(&"font_uneditable_color"), box.bg_color), 4.5)
		for tone: StringName in UiTokens.TONES:
			var banner: Banner = add_child_autofree(Banner.make(tone, "Broken", "Retry"))
			var under := (banner.get_theme_stylebox(&"panel") as StyleBoxFlat).bg_color
			var own := banner.action_button.get_theme_stylebox(&"normal") as StyleBoxFlat
			under = own.bg_color if own.draw_center else under
			assert_gte(UiTokens.contrast(banner.action_button.get_theme_color(&"font_color"), under), 4.5,
				"%s in scheme %d" % [tone, scheme])
