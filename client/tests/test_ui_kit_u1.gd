extends GutTest
## U1 kit gaps and guardrails: TextField actions, closable tabs,
## LinearProgress, Thumbnail, StatusChip, the UiLint rule for screen scripts
## and the layout audit on real screens.

var _path := ""


func before_each() -> void:
	_path = OS.get_cache_dir().path_join("webspace-gut-u1-%d.cfg" % Time.get_ticks_usec())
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


# --- TextField trailing action ----------------------------------------------

func test_text_field_action_needs_text_and_runs_on_enter() -> void:
	var f := TextField.new()
	f.size = Vector2(320, 0)
	_holder(Vector2(400, 200)).add_child(f)
	var sent: Array[String] = []
	var b := f.set_action(&"send", "Send", func() -> void: sent.append(f.text), true)
	assert_eq(b, f.action)
	assert_true(b.disabled, "empty field: nothing to send")
	f.text = "hello"
	assert_false(b.disabled, "text arrived")
	b.pressed.emit()
	f.edit.text_submitted.emit("hello")
	assert_eq(sent, ["hello", "hello"] as Array[String], "tap and Enter both send")
	f.text = "   "
	assert_true(b.disabled, "spaces only")
	f.edit.text_submitted.emit("   ")
	assert_eq(sent.size(), 2, "Enter does nothing while disabled")
	assert_eq(b.accessibility_name, "Send")
	# Changing the action reuses the button.
	assert_eq(f.set_action(&"chevron-right", "Go", func() -> void: pass), b)
	assert_eq(b.icon_name, &"chevron-right")
	f.clear_action()
	assert_null(f.action)


func test_text_field_action_sits_right_of_the_reveal_button() -> void:
	var f := TextField.new()
	_holder(Vector2(400, 200)).add_child(f)
	f.size = Vector2(320, f.size.y)
	f.secret = true
	f.set_action(&"chevron-right", "Join", func() -> void: pass)
	await wait_process_frames(2)
	assert_eq(f.action.offset_right, 0.0)
	assert_eq(f.reveal.offset_right, -Ui.dp(UiTokens.MIN_TOUCH), "reveal left of the action")
	var box := f.edit.get_theme_stylebox(&"normal")
	assert_gt(box.content_margin_right, Ui.dp(UiTokens.MIN_TOUCH * 2 - UiTokens.SPACE_SM) - 1.0, "text stays clear of both")


# --- TabRow: closable browser tabs ---------------------------------------------

func test_closable_tabs_ask_to_close_and_keep_indices_right() -> void:
	var tabs := TabRow.make(["Plaza", "Gallery", "City"])
	tabs.closable = true
	tabs.size = Vector2(600, 48)
	_holder(Vector2(600, 100)).add_child(tabs)
	watch_signals(tabs)
	for b in tabs.buttons:
		assert_not_null(b.get_node_or_null(^"Close"), "close button on %s" % b.text)
	(tabs.buttons[2].get_node(^"Close") as IconButton).pressed.emit()
	assert_signal_emitted_with_parameters(tabs, "tab_close_requested", [2])
	assert_eq(tabs.buttons.size(), 3, "the row only asks")
	tabs.current = 1
	tabs.remove_tab(0)
	assert_eq(tabs.buttons.size(), 2)
	assert_eq(tabs.current, 0, "Gallery stays chosen")
	(tabs.buttons[1].get_node(^"Close") as IconButton).pressed.emit()
	assert_signal_emitted_with_parameters(tabs, "tab_close_requested", [1], 1)
	var mid := InputEventMouseButton.new()
	mid.button_index = MOUSE_BUTTON_MIDDLE
	mid.pressed = true
	tabs.buttons[0].gui_input.emit(mid)
	assert_signal_emitted_with_parameters(tabs, "tab_close_requested", [0], 2)
	var del := InputEventKey.new()
	del.keycode = KEY_DELETE
	del.pressed = true
	tabs.buttons[1].gui_input.emit(del)
	assert_signal_emitted_with_parameters(tabs, "tab_close_requested", [1], 3)
	assert_eq((tabs.buttons[0].get_node(^"Close") as Control).focus_mode, Control.FOCUS_ALL, "keys reach it")
	tabs.remove_tab(0)
	assert_eq(tabs.current, 0, "closing the chosen tab picks its neighbour")
	assert_eq(tabs.buttons[0].text, "City")
	tabs.closable = false
	await wait_process_frames(1)
	assert_null(tabs.buttons[0].get_node_or_null(^"Close"))


func test_tab_row_mirrors_a_model_with_capped_widths() -> void:
	var tabs := TabRow.new()
	tabs.closable = true
	tabs.max_tab_dp = 200.0
	tabs.size = Vector2(300, 48)
	_holder(Vector2(300, 100)).add_child(tabs)
	tabs.set_tab_count(3)
	assert_eq(tabs.buttons.size(), 3)
	tabs.set_tab(1, "A very long space title that does not fit", "https://example.com/a")
	var b := tabs.buttons[1]
	assert_eq(b.text, "A very long space title that does not fit")
	assert_eq(b.tooltip_text, "A very long space title that does not fit\nhttps://example.com/a", "whole title, then the address")
	assert_eq(b.custom_minimum_size.x, Ui.dp(200.0), "fixed width")
	assert_eq(b.text_overrun_behavior, TextServer.OVERRUN_TRIM_ELLIPSIS)
	assert_string_contains((b.get_node(^"Close") as IconButton).accessibility_name, "A very long")
	tabs.set_tab_count(1)
	assert_eq(tabs.buttons.size(), 1)
	assert_eq(String(tabs.buttons[0].name), "Tab0")


# --- LinearProgress ---------------------------------------------------------------

func test_linear_progress_values_and_animation() -> void:
	var bar := LinearProgress.new()
	bar.size = Vector2(200, 4)
	_holder(Vector2(200, 20)).add_child(bar)
	bar.value = 1.4
	assert_eq(bar.value, 1.0, "clamped")
	assert_eq(bar.fill(), Vector2(0, 1))
	assert_false(bar.is_processing(), "determinate: no animation")
	assert_eq(bar.custom_minimum_size.y, Ui.dp(4.0))
	bar.indeterminate = true
	assert_true(bar.is_processing())
	bar._process(LinearProgress.SWEEP_SEC * 0.5)
	var f := bar.fill()
	assert_gt(f.y, f.x, "a segment")
	assert_true(f.x >= 0.0 and f.y <= 1.0)
	bar.visible = false
	assert_false(bar.is_processing(), "stops while hidden")


# --- Thumbnail --------------------------------------------------------------------

func test_thumbnail_rounds_crops_and_falls_back() -> void:
	var t := Thumbnail.make(Color.CORNFLOWER_BLUE, 16.0)
	t.size = Vector2(200, 100)
	_holder(Vector2(300, 200)).add_child(t)
	await wait_process_frames(1)
	var r := Ui.dp(16.0)
	assert_eq(t.radii(), Vector4(r, r, r, r))
	t.top_only = true
	assert_eq(t.radii(), Vector4(r, r, 0, 0), "a picture on top of a card")
	assert_eq((t.material as ShaderMaterial).get_shader_parameter(&"box_size"), Vector2(200, 100))
	t.loading = true
	assert_not_null(t.get_node_or_null(^"Skeleton"), "pulses while loading")
	var img := Image.create(100, 100, false, Image.FORMAT_RGBA8)
	t.texture = ImageTexture.create_from_image(img)
	assert_false(t.loading, "a picture ends loading")
	await wait_process_frames(1)
	assert_null(t.get_node_or_null(^"Skeleton"))
	var cover := t.picture_rects()
	assert_eq(cover[0], Rect2(0, 0, 200, 100), "cover fills the box")
	assert_eq(cover[1], Rect2(0, 25, 100, 50), "and crops the middle")
	t.fit = Thumbnail.Fit.CONTAIN
	var contain := t.picture_rects()
	assert_eq(contain[0], Rect2(50, 0, 100, 100), "contain fits inside")


# --- StatusChip -------------------------------------------------------------------

func test_status_chip_sizes_to_its_text_and_names_itself() -> void:
	var short := StatusChip.make("Offline", &"", &"muted")
	var long := StatusChip.make("Not secure", &"lock-open", &"warn")
	var h := _holder(Vector2(400, 100))
	h.add_child(short)
	h.add_child(long)
	assert_eq(long.accessibility_name, "Not secure")
	assert_eq(long.get_combined_minimum_size().y, Ui.dp(StatusChip.HEIGHT_DP))
	assert_gt(long.get_combined_minimum_size().x, short.get_combined_minimum_size().x, "icon and longer text")
	assert_eq(long.tone, &"warn")


# --- UiLint -----------------------------------------------------------------------

func test_screen_scripts_use_the_kit() -> void:
	assert_eq(UiLint.problems(), PackedStringArray(), "see UiLint.ALLOWED and docs/ui.md")


func test_ui_lint_finds_new_hand_built_controls_and_stale_entries() -> void:
	var dir := "user://lint-%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(dir + "/sub")
	var f := FileAccess.open(dir + "/sub/screen.gd", FileAccess.WRITE)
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


# --- The layout audit on real screens ----------------------------------------------

## Audit problems the screens have today (regular expressions), removed by
## the bundle that moves each screen onto the kit (U2 to U4).
const KNOWN_AUDIT := [
	"StartPage/.*/Address: ",  # U2: the address LineEdit is 44 dp high
	"StartPage/.*/Recent/.*@Button@\\d+: ",  # U2: "History" header button
	"^@ScrollContainer@\\d+/@CenterContainer@\\d+/Box/@Button@\\d+: ",  # U4: error page "Details"
]


var _known_seen := {}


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
	var main: Node = load("res://shell/main.tscn").instantiate()
	main.args_override = args
	main.settings_path = _path
	vp.add_child(main)
	return main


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
			var page := ErrorPage.new()
			page.candidates = func() -> PackedStringArray: return PackedStringArray()
			h.add_child(page)
			page.show_problem("not_found", "", "https://x.example/a")
			await wait_process_frames(2)
			for p in _audit(page): all.append("%s (%s): %s" % ["error page", where, p])
			var s := SettingsScreen.new()
			s.path = _path
			h.add_child(s)
			s.open()
			await wait_process_frames(2)
			for p in _audit(s): all.append("%s (%s): %s" % ["settings", where, p])
			h.queue_free()
			await wait_process_frames(1)
	assert_eq(all, PackedStringArray())
	for k: String in KNOWN_AUDIT:
		assert_true(_known_seen.has(k), "%s is fixed: remove it from KNOWN_AUDIT" % k)
