extends GutTest
## Icons: every listed one loads, only listed ones are bundled, drawn at
## the size shown and in the colour of their tone.


func before_each() -> void:
	Motion.reduce_motion = true


func after_each() -> void:
	Motion.reduce_motion = false
	Ui.set_ui_scale(1.0)
	Ui.set_scheme(UiTokens.Scheme.DARK)


func _scripts(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	for d in DirAccess.get_directories_at(dir):
		if d in ["addons", "tests", ".godot"]:
			continue
		out.append_array(_scripts(dir.path_join(d)))
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
	return out


## A full-screen root on a layer above the test runner's own UI.
func _root() -> Control:
	var layer := CanvasLayer.new()
	layer.layer = 120
	add_child_autofree(layer)
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(root)
	return root


func test_every_listed_icon_loads() -> void:
	for name in UiIcons.NAMES:
		var tex := Ui.icon(name, 24)
		assert_not_null(tex, String(name))
		var img := tex.get_image()
		assert_true(img != null and not img.is_empty(), "%s rasterised" % name)
		assert_true(img.get_used_rect().size.x > 0, "%s draws something" % name)


func test_icons_rasterise_at_the_drawn_size() -> void:
	var small := Ui.icon(&"star", 16)
	var big := Ui.icon(&"star", 32)
	assert_eq(small.get_size(), Vector2(16, 16))
	assert_gt(big.get_image().get_width(), small.get_image().get_width())
	Ui.set_ui_scale(1.5)
	assert_eq(Ui.icon(&"star", 16).get_size(), Vector2(24, 24), "logical size follows the UI size")


func test_a_missing_icon_fails() -> void:
	var tex := UiIcons.texture(&"no-such-icon", 24, 24)
	assert_push_error("no icon named 'no-such-icon'")
	assert_false(UiIcons.has(&"no-such-icon"))
	assert_eq(tex.get_image().get_pixel(12, 12), Color(1, 0, 1), "placeholder is loud magenta")


## Build check: the bundled icons are exactly UiIcons.NAMES, every name is
## used somewhere in the client, and every icon the code asks for is listed.
func test_only_listed_icons_are_bundled() -> void:
	var files := DirAccess.get_files_at(UiIcons.DIR)
	var svgs: Array[StringName] = []
	for f in files:
		if f.ends_with(".svg"):
			svgs.append(StringName(f.get_basename()))
			assert_true(files.has(f + ".import") or OS.has_feature("template"), "%s is imported as Keep File" % f)
	svgs.sort()
	var listed := UiIcons.NAMES.duplicate()
	listed.sort()
	assert_eq(svgs, listed, "res://ui/icons holds exactly UiIcons.NAMES")
	var used := {}
	# gdlint:ignore = max-line-length
	var re := RegEx.create_from_string("(?:(?<![\\w])icon\\(|_fact\\(|set_action\\(|Row\\.make\\([^\\n&]*|icon_name = |icon = |Button\\.make\\(|icon_name\":? ?|\"icon\": |\"[A-Z][A-Za-z ]*\": |\\[&\"[a-z_]+\", (?=&\"[a-z0-9-]+\", \"))&\"([a-z0-9-]+)\"")
	for path in _scripts("res://"):
		for m in re.search_all(FileAccess.get_file_as_string(path)):
			used[StringName(m.get_string(1))] = path
	# The teams' marks are a list of their own.
	for name in TeamMark.ICONS:
		used[name] = "team_mark.gd"
	# And the ones the piece library asks for.
	var named := RegEx.create_from_string("\"icon\": \"([a-z0-9-]+)\"")
	for f in DirAccess.get_files_at(CreatorLibrary.DIR):
		if f.ends_with(".json"):
			for m in named.search_all(FileAccess.get_file_as_string(CreatorLibrary.DIR.path_join(f))):
				used[StringName(m.get_string(1))] = f
	for name in used:
		assert_true(UiIcons.has(name), "%s asks for unlisted icon %s" % [used[name], name])
	for name in UiIcons.NAMES:
		assert_true(used.has(name), "icon %s is bundled but never used" % name)


func test_tinted_icons_and_the_tab_close_icon() -> void:
	var img := UiIcons.image(&"x", 24, Color.RED)
	var found := false
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			if c.a > 0.6:
				found = true
				assert_almost_eq(c.r, 1.0, 0.05)
				assert_almost_eq(c.g, 0.0, 0.05)
				break
		if found:
			break
	assert_true(found, "the icon has opaque pixels (%s)" % img.get_size())
	assert_ne(Ui.icon(&"x", 24, Color.RED), Ui.icon(&"x", 24), "tints are cached apart")
	# TabBar is left only in the debug panel; its close icon still follows the
	# scheme.
	var bar := TabBar.new()
	add_child_autofree(bar)
	var before := bar.get_theme_icon(&"close")
	Ui.set_scheme(UiTokens.Scheme.LIGHT)
	assert_ne(bar.get_theme_icon(&"close"), before, "restyled for the light scheme")
	Ui.set_scheme(UiTokens.Scheme.DARK)


func test_icon_disc_takes_its_colours_from_the_tone() -> void:
	var d := IconDisc.of(&"check", &"good", 88.0, 40.0)
	_root().add_child(d)
	await wait_process_frames(1)
	assert_eq(d.fallback_icon_color, Ui.tone(&"good", &"text"))
	assert_eq(d.custom_minimum_size, Vector2.ONE * Ui.dp(88.0))
	assert_eq(d.fallback_icon_dp, 40.0)
	assert_eq(d.tint, Ui.tone(&"good", &"soft"), "the tone's soft fill")
