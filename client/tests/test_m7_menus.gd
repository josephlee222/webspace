extends GutTest
## v0.2 M7-C, menus, site panel and chat bar (review D4, D5, D6, M6): the
## menu is the kit Menu (a dropdown with keycaps on desktop, an action
## sheet headed by the space on phones), Ctrl+/ lists every shortcut from
## the tables, one site button opens the site panel, and desktop chat is a
## docked bar with an Enter keycap.

var _dir := ""
var _mode: InputMode.Kind


func before_each() -> void:
	_dir = OS.get_cache_dir().path_join("webspace-gut-m7c-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_dir)
	Places.open(_dir.path_join("places.json"))
	Motion.reduce_motion = true
	_mode = InputMode.current


func after_each() -> void:
	Places.flush()
	Places.open(ProjectSettings.globalize_path(Places.FILE))
	Motion.reduce_motion = false
	InputMode.current = _mode
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false


func _space(size := Vector2i(1280, 800)) -> Node:
	var vp := SubViewport.new()
	vp.size = size
	vp.disable_3d = true
	add_child_autofree(vp)
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = PackedStringArray(["--space=" + TestSamples.plaza_glb()])
	main.settings_path = _dir.path_join("settings.cfg")
	vp.add_child(main)
	for i in 600:
		if main.runtime.state == SpaceRuntime.State.READY:
			break
		await wait_process_frames(1)
	assert_eq(main.runtime.state, SpaceRuntime.State.READY, "the plaza loaded")
	await wait_process_frames(2)
	return main


func _key(vp: Viewport, keycode: Key, ctrl := false) -> void:
	for pressed: bool in [true, false]:
		var k := InputEventKey.new()
		k.keycode = keycode
		k.ctrl_pressed = ctrl
		k.pressed = pressed
		vp.push_input(k)
	await wait_process_frames(1)


func _click(vp: Viewport, c: Control) -> void:
	var at := c.get_global_rect().get_center()
	for pressed: bool in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = at
		e.global_position = at
		e.pressed = pressed
		vp.push_input(e)
	await wait_process_frames(1)


func _ids(m: MenuModel) -> Array[StringName]:
	var out: Array[StringName] = []
	for item: Dictionary in m.items():
		if not item.has("separator"):
			out.append(item.id)
	return out


## One table (Commands.LIST) feeds both: each command shows up in a menu,
## the shortcuts sheet or both, except the ones a button carries alone.
func test_every_command_is_in_a_menu_or_the_shortcuts_sheet() -> void:
	var m := MenuModel.new()
	m.in_space = true
	var listed := {}
	for touch: bool in [false, true]:
		m.touch = touch
		for id in _ids(m):
			listed[id] = true
	var labels := {}
	for row: Array in ShortcutsModel.new().commands():
		labels[row[0]] = true
	var button_only := [&"site_info"]  # the lock in the address field
	for id: StringName in Commands.LIST:
		var found: bool = listed.has(id) or labels.has(Commands.label(id)) or id in button_only
		assert_true(found, "%s is in a menu or the shortcuts sheet" % id)
	for id in m.DESKTOP_ITEMS + m.TOUCH_ITEMS:
		assert_true(id == &"" or Commands.LIST.has(id), "menu item %s is a command" % id)


func test_quit_never_shows_where_apps_do_not_quit() -> void:
	var m := MenuModel.new()
	var desktop := not OS.has_feature("android") and not OS.has_feature("ios")
	assert_eq(m.can_quit, desktop, "Quit only on desktop")
	m.can_quit = false  # Android, iOS
	for touch: bool in [false, true]:
		m.touch = touch
		assert_false(&"quit" in _ids(m), "no Quit (touch %s)" % touch)
		var items := m.items()
		assert_false(items[-1].has("separator"), "no separator left dangling")


func test_phone_menu_is_an_action_sheet_headed_by_the_space() -> void:
	var m := MenuModel.new()
	m.touch = true
	m.can_quit = false
	assert_eq(_ids(m), [&"share", &"bookmark", &"people", &"history", &"tabs", &"settings", &"home"] as Array[StringName])
	for item: Dictionary in m.items():
		assert_eq(item.get("shortcut", ""), "", "no shortcuts on touch")
	m.bookmarked = true
	assert_eq(m.text_of(&"bookmark"), "Remove bookmark")
	var vp := SubViewport.new()
	vp.size = Vector2i(844, 390)  # a phone in landscape
	vp.disable_3d = true
	add_child_autofree(vp)
	var holder := Control.new()
	holder.size = Vector2(844, 390)
	vp.add_child(holder)
	Router.mount(holder)
	var menu := Router.open(&"menu", {in_space = true, touch = true, title = "Plaza",
		host = "webspace.cat2.link"}) as MenuScreen
	await wait_process_frames(2)
	assert_true(menu.menu.header.visible, "a header names the space")
	assert_eq(menu.menu.header_title.text, "Plaza")
	assert_eq(menu.menu.header_subtitle.text, "webspace.cat2.link")
	assert_null(menu.button(&"shortcuts"), "no shortcuts sheet on phones")
	# v0.3.1 X6: held sideways it runs down the right edge in two columns,
	# Leave along the bottom, with a close button in the header.
	var mn := menu.menu
	assert_true(mn.side, "a side panel on a sideways phone")
	assert_eq(mn.panel.theme_type_variation, &"SideActionSheet")
	assert_true(mn.header_close.visible, "a close button in the header")
	assert_eq(mn.list.ids(), [&"share", &"people", &"tabs"] as Array[StringName], "left column, row by row")
	assert_eq(mn.list_right.ids(), [&"bookmark", &"history", &"settings"] as Array[StringName], "right column")
	assert_eq(mn.footer_list.ids()[0], &"home", "the last group (Leave, Quit on desktop) along the bottom")
	assert_almost_eq(mn.panel.get_rect().end.x, 844.0 + mn.edge_inset.insets.z, 1.0, "flush with the right edge")
	assert_almost_eq(mn.panel.size.y, 390.0 + mn.edge_inset.insets.y + mn.edge_inset.insets.w, 1.0, "full height")
	assert_true(mn.item(&"home").get_global_rect().end.y <= 390.0 + 0.5, "Leave is on the screen")
	assert_eq(mn.list.item(&"share").get_global_rect().position.y, mn.list_right.item(&"bookmark").get_global_rect().position.y,
		"the columns' rows line up")
	mn.header_close.pressed.emit()
	await wait_process_frames(1)
	assert_false(Router.is_open(&"menu"), "the close button closes it")
	Router.reset()


func test_tabs_page_lists_the_open_tabs() -> void:
	var m := MenuModel.new()
	m.touch = true
	m.page = &"tabs"
	m.tab_list = [{title = "Plaza", current = false}, {title = "Farm", current = true}]
	assert_eq(_ids(m), [&"tab:0", &"tab:1", &"new_tab", &"close_tab"] as Array[StringName])
	var items := m.items()
	assert_true(items[1].checked, "the current tab has the check mark")
	assert_true(items[0].data, "tab titles are data")
	assert_eq(MenuModel.tab_index(&"tab:1"), 1)
	assert_eq(MenuModel.tab_index(&"history"), -1)
	var menu := Menu.make(items, "Tabs")
	assert_eq(menu.item(&"tab:1").auto_translate_mode, Node.AUTO_TRANSLATE_MODE_DISABLED, "titles shown as they are")
	menu.free()


func test_ctrl_slash_opens_the_shortcuts_sheet_from_the_tables() -> void:
	var main := await _space()
	var vp := main.get_viewport()
	await _key(vp, KEY_SLASH, true)
	assert_true(Router.is_open(&"shortcuts"), "Ctrl+/ opens it")
	var sheet := Router.screen(&"shortcuts") as ShortcutsScreen
	var caps := sheet.rows.find_children("*", "KeyCap", true, false)
	var want := ShortcutsModel.new()
	assert_eq(caps.size(), want.moving().size() + want.commands().size(), "a keycap row per binding")
	await _key(vp, KEY_ESCAPE)
	assert_false(Router.is_open(&"shortcuts"), "Esc closes it")


func test_the_site_button_opens_the_site_panel() -> void:
	var main := await _space()
	var vp := main.get_viewport()
	var field: TextField = main.shell.address
	assert_eq(field.leading_icon, &"file-text", "a local file shows a file icon")
	assert_false(field.edit.clear_button_enabled, "no × at rest")
	await _click(vp, field.leading_button)
	assert_true(Router.is_open(&"site"), "the icon opens the site panel")
	var site := Router.screen(&"site") as SiteScreen
	assert_eq(site.header.title, "A file on this device")
	assert_false(site.server_row.visible, "no server for a file")
	assert_false(site.room_row.visible, "nor a room")
	assert_eq(site.address_field.text, TestSamples.plaza_glb())
	assert_false(site.address_field.edit.editable, "selectable, not editable")
	await _key(vp, KEY_ESCAPE)
	assert_false(Router.is_open(&"site"))
	field.edit.grab_focus()
	await wait_process_frames(1)
	assert_true(field.edit.clear_button_enabled, "the × shows while editing")


func test_site_model_for_each_kind_of_address() -> void:
	var m := SiteModel.new()
	m.set_from({url = "https://webspace.cat2.link/plaza", in_room = true, people = 3})
	assert_eq(m.icon(), &"lock")
	assert_eq(m.tone(), &"good")
	assert_eq(m.server(), "webspace.cat2.link")
	assert_eq(m.room(), "Joined · 3 people here")
	m.set_from({url = "http://192.168.1.4:8080/plaza"})
	assert_eq(m.icon(), &"lock-open")
	assert_eq(m.tone(), &"warn")
	assert_string_contains(m.room(), "No room")
	m.set_from({url = "https://x.example/a", failed = true})
	assert_eq(m.icon(), &"triangle-alert")
	assert_eq(m.room(), "", "no room line when it failed")


func test_desktop_chat_is_a_docked_bar_with_an_enter_keycap() -> void:
	InputMode.current = InputMode.Kind.MOUSE
	var main := await _space()
	var chat: ChatPanel = main.chat
	chat._show_room_ui(true)
	await wait_process_frames(1)
	assert_true(chat.log_view.docked, "docked on desktop with a mouse")
	assert_false(chat.chat_button.visible, "no chat disc")
	assert_false(chat.people_button.visible, "no people disc")
	assert_true(chat.log_view.input.visible, "the bar is always there")
	assert_true(chat.log_view.enter_cap.visible, "with an Enter keycap at rest")
	chat.log_view.open_input()
	await wait_process_frames(1)
	assert_false(chat.log_view.enter_cap.visible, "the keycap steps aside while typing")
	chat.log_view.close_input()
	await wait_process_frames(1)
	assert_true(chat.log_view.input.visible, "closing keeps the bar")
	InputMode.current = InputMode.Kind.TOUCH
	InputMode.changed.emit(InputMode.current)
	await wait_process_frames(2)
	assert_false(chat.log_view.docked, "touch keeps the discs")
	assert_true(chat.chat_button.visible)


func test_the_tabs_item_lists_tabs_and_a_pick_switches() -> void:
	var main := await _space(Vector2i(844, 390))
	main.tabs.new_tab()
	await wait_process_frames(1)
	assert_eq(main.tabs.current, 1)
	main.commands.run(&"tabs")
	await wait_process_frames(2)
	assert_true(Router.is_open(&"menu"), "Tabs opens the tab list")
	var screen := Router.screen(&"menu") as MenuScreen
	assert_eq(screen.menu.header_title.text, "Tabs")
	assert_true(screen.menu.list.is_checked(&"tab:1"), "the new tab is the current one")
	screen.button(&"tab:0").pressed.emit()
	await wait_process_frames(1)
	assert_eq(main.tabs.current, 0, "a pick switches to that tab")
	assert_false(Router.is_open(&"menu"), "and closes the list")
