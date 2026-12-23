extends GutTest
## UiLint's rule for screen scripts, and the layout audit on real screens.

var _path := ""

## Audit problems the screens have today (regular expressions). None: fix the
## screen rather than add to it.
const KNOWN_AUDIT: Array[String] = []
var _known_seen := {}


func before_each() -> void:
	_path = OS.get_cache_dir().path_join("webspace-gut-audit-%d.cfg" % Time.get_ticks_usec())
	Motion.reduce_motion = true


func after_each() -> void:
	DirAccess.remove_absolute(_path)
	Motion.reduce_motion = false
	Ui.set_ui_scale(1.0)
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false


func _holder(size: Vector2) -> Control:
	var h := Control.new()
	h.size = size
	add_child_autofree(h)
	return h


func _audit(root: Node) -> PackedStringArray:
	var out := PackedStringArray()
	for p in UiAudit.touch_sizes(root) + UiAudit.names(root) + UiAudit.focusable(root):
		var known := false
		for k: String in KNOWN_AUDIT:
			var re := RegEx.create_from_string(k)
			if re.search(p):
				known = true
				_known_seen[k] = true
		if not known:
			out.append(p)
	return out


func _main_in(size: Vector2, args: PackedStringArray) -> Node:
	var vp := SubViewport.new()
	vp.size = Vector2i(size)
	vp.disable_3d = true
	add_child_autofree(vp)
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = args
	main.settings_path = _path
	vp.add_child(main)
	return main


func test_screen_scripts_use_the_kit() -> void:
	assert_eq(UiLint.all_problems(), PackedStringArray(), "see UiLint.ALLOWED and docs/ui.md")


func test_ui_lint_finds_new_hand_built_controls_and_stale_entries() -> void:
	var dir := "user://lint-%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(dir + "/sub")
	var f := FileAccess.open(dir + "/sub/screen.gd", FileAccess.WRITE)
	# gdlint:ignore = max-line-length
	f.store_string("extends Control\n# LineEdit.new() in a comment is fine\nvar e := LineEdit.new()\nvar r := RichTextLabel.new()\nfunc _ready():\n\tadd_theme_color_override(\"font_color\", Color.RED)\n")
	f.close()
	var found := UiLint.scan(dir)
	assert_eq(found, {"sub/screen.gd": {"line_edit": [3], "theme_override": [6]}})
	var problems := UiLint.problems(dir, {"sub/screen.gd": ["theme_override", "tab_bar"]})
	assert_eq(problems.size(), 2)
	assert_string_contains(problems[0], "sub/screen.gd:3 line_edit")
	assert_string_contains(problems[1], "tab_bar: no longer used")
	DirAccess.remove_absolute(dir + "/sub/screen.gd")
	DirAccess.remove_absolute(dir + "/sub")
	DirAccess.remove_absolute(dir)


func test_ui_lint_finds_sizes_that_do_not_follow_and_raw_panel_names() -> void:
	var dir := "user://lint-%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(dir + "/view.gd", FileAccess.WRITE)
	f.store_string("\n".join([
		"a.custom_minimum_size.y = Ui.dp(HEIGHT_DP)",
		"b.custom_minimum_size = Vector2.ONE * Ui.dp(SIDE_DP)",
		"c.custom_minimum_size = Vector2(Ui.dp(W_DP), Ui.dp(H_DP))",
		"d.icon = Ui.icon(&\"plus\", 18)",
		"e.theme_type_variation = &\"Page\"",
		"f.custom_minimum_size.x = minf(Ui.dp(MAX_DP), size.x)",
		"_far = Ui.dp(FAR_DP)",
	]))
	f.close()
	assert_eq(UiLint.scan(dir), {"view.gd": {"frozen_size": [1, 2, 3], "frozen_icon": [4], "raw_panel_variation": [5]}})
	DirAccess.remove_absolute(dir + "/view.gd")
	DirAccess.remove_absolute(dir)


func test_real_screens_pass_the_audit() -> void:
	var all := PackedStringArray()
	for ui_size: float in [0.8, 1.5]:
		Ui.set_ui_scale(ui_size)
		for size: Vector2 in [Vector2(400, 860), Vector2(1280, 800)]:
			var where := "%s at %.1fx" % [size, ui_size]
			var start := _main_in(size, PackedStringArray(["--no-start-args"]))
			await wait_process_frames(3)
			for p in _audit(start): all.append("%s (%s): %s" % ["start page", where, p])
			start.get_parent().queue_free()
			var space := _main_in(size, PackedStringArray(["--space=" + TestSamples.plaza_glb()]))
			await wait_process_frames(4)
			for p in _audit(space): all.append("%s (%s): %s" % ["HUD", where, p])
			space.get_parent().queue_free()
			var h := _holder(size)
			var page := ErrorScreen.new()
			var em := ErrorModel.new()
			em.candidates = func() -> PackedStringArray: return PackedStringArray()
			page.model = em
			h.add_child(page)
			page.open({kind = "not_found", url = "https://x.example/a"})
			await wait_process_frames(2)
			for p in _audit(page): all.append("%s (%s): %s" % ["error page", where, p])
			Settings.open(_path)
			var s := SettingsScreen.new()
			h.add_child(s)
			s.open()
			await wait_process_frames(2)
			for p in _audit(s): all.append("%s (%s): %s" % ["settings", where, p])
			h.queue_free()
			await wait_process_frames(1)
	assert_eq(all, PackedStringArray())
	for k: String in KNOWN_AUDIT:
		assert_true(_known_seen.has(k), "%s is fixed: remove it from KNOWN_AUDIT" % k)


## A page with a `text` of `ink` at the top left, and the picture of it.
func _page_with(text: Control) -> Control:
	var page := _holder(Vector2(200, 100))
	page.add_child(text)
	text.size = Vector2(100, 40)
	return page


func _picture(color: Color) -> Image:
	var img := Image.create_empty(int(get_viewport().get_visible_rect().size.x),
		int(get_viewport().get_visible_rect().size.y), false, Image.FORMAT_RGBA8)
	img.fill(color)
	return img


func test_the_audit_measures_contrast_with_what_is_behind() -> void:
	var page := _page_with(Text.make("Hello", &"body"))
	await wait_process_frames(1)
	assert_eq(UiAudit.contrast(page, _picture(Color.BLACK)), PackedStringArray())
	var found := UiAudit.contrast(page, _picture(Color.WHITE))
	assert_eq(found.size(), 1, "light text on a white panel")
	assert_string_contains(found[0], "contrast")


func test_the_contrast_audit_skips_what_nobody_reads() -> void:
	var white := _picture(Color.WHITE)
	var off := B.button("Save", &"plain")
	off.disabled = true
	for c: Control in [off, Text.outlined("Tap to place", &"caption"), Text.make("", &"body")]:
		assert_eq(UiAudit.contrast(_page_with(c), white), PackedStringArray())
	var under := _page_with(Text.make("Hello", &"body"))
	var page := ColorRect.new()
	page.size = under.size
	under.add_child(page)
	assert_eq(UiAudit.contrast(under, white), PackedStringArray(), "a page over it")


## The walk used to stop at the app's own plain nodes, so it checked nothing
## from the root.
func test_the_audit_finds_controls_off_the_screen_under_plain_nodes() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(300, 200)
	add_child_autofree(vp)
	var plain := Node.new()
	vp.add_child(plain)
	var page := Control.new()
	plain.add_child(page)
	page.size = Vector2(300, 200)
	var b := B.button("Save", &"filled")
	page.add_child(b)
	assert_eq(UiAudit.clipped_text(vp), PackedStringArray())
	b.position = Vector2(280, 0)
	assert_eq(UiAudit.clipped_text(vp).size(), 1, "past the right edge")
	b.position = Vector2(0, 190)
	assert_eq(UiAudit.clipped_text(vp).size(), 1, "past the bottom")
	var scroll := B.scroll()
	page.add_child(scroll)
	b.reparent(scroll)
	b.position = Vector2(0, 190)
	assert_eq(UiAudit.clipped_text(vp), PackedStringArray(), "a page that scrolls down to it")


## The debug card was a pill with five lines in it: its corners were as round
## as half its height, so the first and last lines ran out of it.
func test_the_audit_finds_text_past_rounded_corners() -> void:
	var page := Control.new()
	add_child_autofree(page)
	var one := B.card(Text.body("One line"), &"ChipCard")
	page.add_child(one)
	await wait_process_frames(2)
	assert_eq(UiAudit.past_corners(page), PackedStringArray(), "a pill holds one line")
	(one.get_child(0) as Label).text = "Several\nlines\nof\nsmall\ntext"
	await wait_process_frames(2)
	assert_eq(UiAudit.past_corners(page).size(), 1, "but not several")
	B.look(one, &"ReadoutPanel")
	await wait_process_frames(2)
	assert_eq(UiAudit.past_corners(page), PackedStringArray(), "small corners do")
