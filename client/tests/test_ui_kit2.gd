extends GutTest
## UI kit 2, K1: tokens and ThemeBuilder, UiStack, Dialog, Menu, Snackbar,
## ListRow, TextField, Text helpers, and the no-new-overrides rule.

## Theme overrides each shell script may still set (dynamic colours and
## sizes that depend on the layout). Lower a number when you remove one;
## a new override should be a theme variation or a kit control instead.
const OVERRIDES_ALLOWED := {
	"res://shell/browser_shell.gd": 4,
	"res://shell/chat_panel.gd": 1,
	"res://shell/debug/debug_panel.gd": 4,
	"res://shell/errors/error_page.gd": 3,
	"res://shell/errors/room_notice.gd": 4,
	"res://shell/layout/hud_layout.gd": 1,
	"res://shell/places/address_suggest.gd": 1,
	"res://shell/portal_card.gd": 4,
	"res://shell/settings/settings_screen.gd": 1,
	"res://shell/start_page.gd": 6,
}


func after_each() -> void:
	Snackbar.clear_all()
	Ui.set_scheme(UiTokens.Scheme.DARK)
	Ui.set_space_accent(Color(0, 0, 0, 0))
	Ui.set_ui_scale(1.0)
	for layer in UiStack.Layer.values():
		for c in UiStack.host(layer).get_children():
			c.free()


func _host(size := Vector2(1280, 720)) -> Control:
	var host := Control.new()
	host.size = size
	add_child_autofree(host)
	return host


## A phone-sized viewport: Ui.is_compact() is true inside it.
func _phone() -> Control:
	var vp := SubViewport.new()
	vp.size = Vector2i(400, 800)
	add_child_autofree(vp)
	var root := Control.new()
	root.size = Vector2(400, 800)
	vp.add_child(root)
	return root


# --- tokens and ThemeBuilder ------------------------------------------------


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


# --- UiStack ------------------------------------------------------------------


class FakeLayer:
	extends Control
	var open := false
	var closed_count := 0

	func is_open() -> bool:
		return open

	func close() -> void:
		open = false
		closed_count += 1


func _fake(layer: int, host: Control) -> FakeLayer:
	var f := FakeLayer.new()
	host.add_child(f)
	UiStack.track(f, layer)
	return f


func test_back_closes_the_top_layer_first() -> void:
	var host := _host()
	var sheet := _fake(UiStack.Layer.SHEET, host)
	var page := _fake(UiStack.Layer.PAGE, host)
	var dialog := _fake(UiStack.Layer.DIALOG, host)
	assert_null(UiStack.top(), "nothing open")
	assert_false(UiStack.close_top())
	dialog.open = true
	sheet.open = true
	page.open = true
	UiStack.raise(sheet)  # opened last, but a lower layer
	assert_eq(UiStack.top(), dialog, "a dialog is above a page and a sheet")
	assert_eq(UiStack.open_stack(), [sheet, page, dialog] as Array[Node])
	assert_true(UiStack.close_top())
	assert_eq(UiStack.top(), page)
	UiStack.close_top()
	assert_eq(UiStack.top(), sheet)
	UiStack.close_top()
	assert_false(UiStack.any_open())
	assert_eq([sheet.closed_count, page.closed_count, dialog.closed_count], [1, 1, 1])


func test_same_layer_last_opened_is_on_top() -> void:
	var host := _host()
	var a := _fake(UiStack.Layer.SHEET, host)
	var b := _fake(UiStack.Layer.SHEET, host)
	a.open = true
	b.open = true
	UiStack.raise(b)
	UiStack.raise(a)
	assert_eq(UiStack.top(), a, "raised last")
	a.visible = false
	a.visible = true  # showing again raises it too
	b.visible = false
	b.visible = true
	assert_eq(UiStack.top(), b)


func test_freed_overlays_drop_out() -> void:
	var host := _host()
	var a := _fake(UiStack.Layer.DIALOG, host)
	a.open = true
	assert_eq(UiStack.top(), a)
	a.free()
	assert_null(UiStack.top())


# --- Dialog -------------------------------------------------------------------


func test_dialog_desktop_form_is_a_centred_card() -> void:
	var host := _host()
	var d := Dialog.confirm("Clear history?", "This can't be undone.", "Clear", Dialog.Style.DANGER)
	watch_signals(d)
	d.open(host)
	await wait_process_frames(2)
	assert_false(d.compact)
	Motion.finish_now(d.panel)
	assert_eq(d.panel.theme_type_variation, &"DialogPanel")
	var r := d.panel.get_rect()
	assert_almost_eq(r.get_center().x, host.size.x / 2.0, 1.0, "centred")
	assert_almost_eq(r.size.x, Ui.dp(d.desktop_width), 1.0, "card width")
	assert_true(d.actions is HBoxContainer, "actions in a row")
	assert_eq(d.actions.get_child(1).name, "ok", "primary last on desktop")
	assert_eq(d.action(&"ok").theme_type_variation, &"DangerButton")
	assert_gte(d.action(&"ok").get_combined_minimum_size().y, Ui.MIN_TOUCH - 0.5)
	assert_eq(UiStack.top(), d)
	UiStack.close_top()  # Back
	assert_signal_emitted_with_parameters(d, "chosen", [Dialog.CANCEL, ""])
	assert_false(d.is_open())


func test_dialog_phone_form_is_a_bottom_sheet() -> void:
	var root := _phone()
	var d := Dialog.confirm("Leave space?", "", "Leave")
	d.open(root)
	await wait_process_frames(2)
	assert_true(d.compact, "phone viewport")
	assert_eq(d.panel.theme_type_variation, &"ActionSheet")
	Motion.finish_now(d.panel)
	var r := d.panel.get_rect()
	assert_almost_eq(r.end.y, root.size.y, 1.0, "along the bottom edge")
	assert_almost_eq(r.size.x, root.size.x, 1.0, "full width")
	assert_true(d.actions is VBoxContainer, "actions stacked")
	assert_eq(d.actions.get_child(0).name, "ok", "primary on top on phones")
	assert_eq(d.action(&"ok").size_flags_horizontal, Control.SIZE_EXPAND_FILL)


func test_dialog_field_submits_the_primary_action() -> void:
	var host := _host()
	var d := Dialog.make("Room password")
	var f := d.add_field("", "", "Password", true)
	d.add_action(Dialog.CANCEL, "Cancel")
	d.add_action(&"join", "Join", Dialog.Style.ACCENT)
	watch_signals(d)
	d.open(host)
	await wait_process_frames(2)
	assert_true(f.edit.has_focus(), "the field takes focus")
	f.text = "hunter2"
	f.edit.text_submitted.emit(f.text)
	assert_signal_emitted_with_parameters(d, "chosen", [&"join", "hunter2"])


func test_dialog_holds_at_most_three_actions() -> void:
	var d := Dialog.make("Too many")
	for i in 3:
		d.add_action(StringName("a%d" % i), "A")
	assert_null(d.add_action(&"a3", "A"))
	assert_push_error("at most 3 actions")
	d.free()


# --- Menu ---------------------------------------------------------------------


func _items() -> Array:
	return [
		{id = &"open", text = "Open", icon = &"external-link", shortcut = "Enter"},
		{id = &"grid", text = "Show grid", checked = true},
		{separator = true},
		{id = &"remove", text = "Remove", icon = &"trash-2", destructive = true},
	]


func test_menu_desktop_form_is_a_popover_by_its_anchor() -> void:
	var host := _host()
	var anchor := Button.new()
	anchor.position = Vector2(1200, 40)
	anchor.size = Vector2(48, 48)
	host.add_child(anchor)
	var m := Menu.make(_items(), "Plaza")
	watch_signals(m)
	m.open_at(anchor, host)
	await wait_process_frames(2)
	Motion.finish_now(m.panel)
	assert_eq(m.panel.theme_type_variation, &"MenuPanel")
	var r := m.panel.get_rect()
	assert_almost_eq(r.position.y, anchor.get_rect().end.y + Ui.dp(Overlay.POPOVER_GAP), 1.0, "below the anchor")
	assert_lte(r.end.x, host.size.x, "kept on screen")
	assert_false(m.title_label.visible, "the title is for phones")
	assert_true(m.list.is_checked(&"grid"))
	assert_eq(m.list.item(&"remove").theme_type_variation, &"FlatDangerButton")
	for id in m.list.ids():
		assert_gte(m.list.item(id).get_combined_minimum_size().y, Ui.MIN_TOUCH - 0.5, "%s touch height" % id)
	assert_eq(UiStack.top(), m)
	m.list.item(&"remove").pressed.emit()
	assert_signal_emitted_with_parameters(m, "picked", [&"remove"])
	assert_false(m.is_open())


func test_menu_phone_form_is_an_action_sheet() -> void:
	var root := _phone()
	var anchor := Button.new()
	root.add_child(anchor)
	var m := Menu.make(_items(), "Plaza")
	watch_signals(m)
	m.open_at(anchor, root)
	await wait_process_frames(2)
	Motion.finish_now(m.panel)
	assert_eq(m.panel.theme_type_variation, &"ActionSheet")
	assert_almost_eq(m.panel.get_rect().end.y, root.size.y, 1.0, "along the bottom")
	assert_true(m.title_label.visible, "names what it is about")
	m.dismiss()  # Back
	assert_signal_not_emitted(m, "picked")
	assert_false(m.is_open())


# --- Snackbar -----------------------------------------------------------------


func test_snackbars_queue_and_urgent_ones_replace() -> void:
	var first := Snackbar.say("One")
	var second := Snackbar.say("Two")
	assert_eq(Snackbar.current(), first, "one at a time")
	assert_false(second.is_inside_tree(), "the next waits")
	var urgent := Snackbar.say("Now", "", Callable(), Snackbar.SHORT, true)
	assert_eq(Snackbar.current(), urgent, "urgent replaces at once")
	assert_false(UiStack.close_top(), "Back does not close a snackbar")
	urgent.leave()
	await wait_process_frames(1)
	Motion.finish_now(urgent)
	await wait_until(func() -> bool: return Snackbar.current() == second, 2.0)
	assert_eq(Snackbar.current(), second, "then the queue goes on")


func test_snackbar_action_and_placement() -> void:
	var undone := [false]
	UiStack.bottom_clearance = 120.0
	var bar := Snackbar.say("Bookmark removed", "Undo", func() -> void: undone[0] = true)
	await wait_process_frames(2)
	Motion.finish_now(bar)
	var area := bar.get_parent_control().size
	assert_almost_eq(bar.get_rect().end.y, area.y - Ui.dp(Snackbar.MARGIN) - 120.0, 1.0, "above the thumb cluster")
	assert_almost_eq(bar.get_rect().get_center().x, area.x / 2.0, 1.0, "centred")
	assert_gte(bar.action_button.get_combined_minimum_size().y, Ui.MIN_TOUCH - 0.5)
	bar.action_button.pressed.emit()
	assert_true(undone[0], "the action runs")
	assert_false(bar.is_open(), "and the snackbar leaves")
	UiStack.bottom_clearance = 0.0


# --- ListRow, TextField, Text -------------------------------------------------


func test_list_row_parts() -> void:
	var host := _host()
	var row := ListRow.make("Plaza", "webspace.cat2.link · now", &"history")
	row.add_chevron()
	host.add_child(row)
	await wait_process_frames(1)
	assert_gte(row.get_combined_minimum_size().y, Ui.MIN_TOUCH, "touch height")
	assert_true(row.subtitle_label.visible)
	assert_eq(row.subtitle_label.theme_type_variation, &"CaptionLabel")
	assert_eq(row.accessibility_name, "Plaza")
	var plain := ListRow.make("Ada")
	var sw := plain.add_switch(false)
	host.add_child(plain)
	await wait_process_frames(1)
	assert_false(plain.subtitle_label.visible)
	plain.pressed.emit()
	assert_true(sw.button_pressed, "a tap on the row flips its switch")


func test_text_field_help_error_and_password() -> void:
	var host := _host()
	var f := TextField.new()
	f.label_text = "Password"
	f.help_text = "Ask the host"
	f.secret = true
	host.add_child(f)
	await wait_process_frames(1)
	assert_true(f.label.visible)
	assert_eq(f.help.text, "Ask the host")
	assert_eq(f.edit.virtual_keyboard_type, LineEdit.KEYBOARD_TYPE_PASSWORD)
	assert_not_null(f.reveal, "passwords get a show button")
	f.reveal.pressed.emit()
	assert_false(f.edit.secret, "shown")
	assert_eq(f.reveal.icon_name, &"eye-off")
	f.error = "Wrong password"
	assert_eq(f.help.text, "Wrong password", "the error replaces the help")
	assert_eq(f.help.theme_type_variation, &"DangerLabel")
	assert_eq(f.edit.theme_type_variation, &"ErrorEdit")
	f.edit.text = "x"
	f.edit.text_changed.emit("x")
	assert_eq(f.error, "", "typing clears the error")
	assert_eq(f.help.text, "Ask the host")
	watch_signals(f)
	f.edit.text_submitted.emit("x")
	assert_signal_emitted_with_parameters(f, "submitted", ["x"])
	assert_gte(f.edit.get_combined_minimum_size().y, Ui.MIN_TOUCH - 0.5)


func test_text_helpers_use_the_type_scale() -> void:
	var theme := ThemeDB.get_project_theme()
	assert_eq(Text.title("a").theme_type_variation, &"TitleLabel")
	assert_eq(Text.heading("a").theme_type_variation, &"HeadingLabel")
	assert_eq(Text.caption("a").theme_type_variation, &"CaptionLabel")
	assert_eq(Text.muted("a").theme_type_variation, &"MutedLabel")
	assert_eq(Text.danger("a").theme_type_variation, &"DangerLabel")
	assert_eq(Text.mono("a").theme_type_variation, &"MonoLabel")
	assert_eq(Text.body("a", true).theme_type_variation, &"OutlinedLabel")
	assert_eq(theme.get_font_size(&"font_size", &"TitleLabel"), UiTokens.TYPE_TITLE)
	assert_eq(theme.get_font_size(&"font_size", &"CaptionLabel"), UiTokens.TYPE_CAPTION)
	assert_gt(theme.get_constant(&"outline_size", &"OutlinedLabel"), 0)
	var l := Text.line("A long title")
	assert_eq(l.text_overrun_behavior, TextServer.OVERRUN_TRIM_ELLIPSIS)


# --- rules ----------------------------------------------------------------------


## Screens style through the theme and the kit, not per-screen overrides.
func test_no_new_theme_overrides_in_shell() -> void:
	var re := RegEx.create_from_string("add_theme_[a-z_]+_override\\(")
	var found := {}
	for path in _scripts("res://shell"):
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


func test_tinted_icons_and_the_tab_close_icon() -> void:
	var img := UiIcons._rasterise(&"x", 24, Color.RED)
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
	var strip := TabStrip.new()
	add_child_autofree(strip)
	var before := strip.bar.get_theme_icon(&"close")
	Ui.set_scheme(UiTokens.Scheme.LIGHT)
	assert_ne(strip.bar.get_theme_icon(&"close"), before, "restyled for the light scheme")
	Ui.set_scheme(UiTokens.Scheme.DARK)
