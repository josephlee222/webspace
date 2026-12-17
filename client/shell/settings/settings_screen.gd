class_name SettingsScreen
extends Control
## Settings (plan M6.2). Two panes (sections on the left, the chosen one on
## the right) when there is room; on narrower screens a list of sections
## that drills into one section at a time, Back returning to the list (U4).
## Every change is saved through UserSettings at once and announced
## with `changed`; main applies it live (apply_setting). Nothing here talks
## to the engine or other systems directly, so adding a setting is a key in
## UserSettings, a row here and one line in main.

signal changed(key: String, value: Variant)
signal closed

## Two panes from this width (dp).
const TWO_PANE_WIDTH := 720.0
const SECTIONS := ["You", "Display", "Controls", "When the app opens", "Identity", "Storage", "About"]
const ICONS := {
	"You": &"user", "Display": &"monitor", "Controls": &"gamepad-2", "When the app opens": &"app-window",
	"Identity": &"key-round", "Storage": &"hard-drive", "About": &"info",
}
## Width of the section list in two panes (dp).
const NAV_WIDTH := 240.0
const GRAPHICS := ["auto", "low", "medium", "high"]
const FRAME_RATES := ["auto", "30", "60", "max"]
const MOTION := ["", "on", "off"]
const OPEN_AT := ["start", "last"]
const THEMES := UiTokens.SCHEME_IDS
const CHAT_OVERLAYS := [ChatPanel.OVERLAY_ALL, ChatPanel.OVERLAY_MENTIONS, ChatPanel.OVERLAY_OFF]

var runtime: SpaceRuntime  # storage size and clearing
var identity: IdentityStore  # saved identities count
## Settings file (tests use their own).
var path := UserSettings.PATH

## Widest the settings column gets on big screens (dp).
const MAX_BODY_WIDTH := 760.0

var two_pane := false
## Narrow screens: one section is open (true) or the list shows (false).
var drilled := false
var margin: MarginContainer
var head_title: Label
var nav: VBoxContainer
var nav_scroll: ScrollContainer
var body: VBoxContainer
var body_scroll: ScrollContainer
var sections := {}  # title -> VBoxContainer
var rows := {}  # settings key -> row control
var current := "You"
var cache_row: ListRow
var history_row: ListRow
var identities_label: Label
var remap: RemapList
## The last confirm opened (tests).
var dialog: Dialog

var _nav_rows := {}  # title -> ListRow
var _section_titles := {}  # title -> Label


func _init() -> void:
	name = "Settings"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	UiStack.track(self, UiStack.Layer.PAGE)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := Panel.new()
	bg.theme_type_variation = &"Page"
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	Ui.bleed(bg)  # the page colour reaches under notches; the content doesn't
	_build()
	resized.connect(_layout)
	_layout()


func is_open() -> bool:
	return visible


## Opens at `section` (a SECTIONS title, or "storage" style lower case), or
## where it was; on narrow screens "" opens the list of sections.
func open(section := "") -> void:
	drilled = false
	for s: String in SECTIONS:
		if s.to_lower() == section.to_lower():
			current = s
			drilled = true
	refresh()
	_layout()
	Motion.show(self, Motion.Kind.SLIDE_UP)


## Shows `section`: the right pane, or its own page on narrow screens.
func show_section(section: String) -> void:
	if remap:
		remap.cancel()
	current = section
	drilled = true
	_layout()
	body_scroll.scroll_vertical = 0
	if not two_pane:
		Motion.show(body_scroll, Motion.Kind.FADE, Motion.FAST)
	UiStack.focus_first(body)


## Back, Esc and the header's arrow: a narrow screen's open section goes
## back to the list; otherwise settings close.
func close() -> void:
	if not visible:
		return
	if drilled and not two_pane:
		back_to_list()
		return
	if remap:
		remap.cancel()
	Motion.hide(self, Motion.Kind.SLIDE_UP, Motion.FAST)
	closed.emit()


func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed(&"ui_cancel") and UiStack.top() == self:
		close()
		get_viewport().set_input_as_handled()


func back_to_list() -> void:
	if remap:
		remap.cancel()
	var was := current
	drilled = false
	_layout()
	Motion.show(nav_scroll, Motion.Kind.FADE, Motion.FAST)
	if _nav_rows.has(was):
		(_nav_rows[was] as Control).grab_focus.call_deferred()


## Re-reads values that change outside settings (cache size, history).
func refresh() -> void:
	if cache_row == null:
		return
	var bytes: int = runtime.cache_bytes() if runtime else 0
	cache_row.subtitle = String.humanize_size(bytes)
	var places := get_tree().root.get_node_or_null(^"Places") if is_inside_tree() else null
	var count: int = places.history_count() if places else 0
	history_row.subtitle = "%d %s · bookmarks are kept" % [count, "space" if count == 1 else "spaces"]
	var n := identity.origins().size() if identity else 0
	identities_label.text = "Saved identities · %d %s" % [n, "server" if n == 1 else "servers"]


func _build() -> void:
	margin = MarginContainer.new()
	margin.theme_type_variation = &"Pad16"
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(margin)
	var outer := VBoxContainer.new()
	margin.add_child(outer)
	var head := HBoxContainer.new()
	head.name = "Head"
	head.theme_type_variation = &"SnugHBox"
	outer.add_child(head)
	var back := IconButton.make(&"chevron-left", "Back (Esc)", close)
	back.name = "Close"
	head.add_child(back)
	head_title = Text.line("Settings", &"HeadingLabel")
	head_title.name = "Title"
	head_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	head_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(head_title)
	var panes := HBoxContainer.new()
	panes.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panes.theme_type_variation = &"LooseHBox"
	outer.add_child(panes)
	nav_scroll = ScrollContainer.new()
	nav_scroll.follow_focus = true  # keys and gamepads scroll the list
	nav_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	nav_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panes.add_child(nav_scroll)
	nav = VBoxContainer.new()
	nav.name = "Sections"
	nav.theme_type_variation = &"TightVBox"
	nav.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nav_scroll.add_child(nav)
	body_scroll = ScrollContainer.new()
	body_scroll.follow_focus = true
	body_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panes.add_child(body_scroll)
	body = VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.theme_type_variation = &"WideVBox"
	body_scroll.add_child(body)

	for s: String in SECTIONS:
		var row := ListRow.make(s, "", ICONS[s])
		row.name = "Nav" + s.replace(" ", "")
		row.add_chevron()
		row.pressed.connect(show_section.bind(s))
		nav.add_child(row)
		_nav_rows[s] = row
		var box := VBoxContainer.new()
		box.name = s.replace(" ", "")
		var heading := Text.title(s)
		box.add_child(heading)
		_section_titles[s] = heading
		body.add_child(box)
		sections[s] = box
	_build_you(sections["You"])
	_build_display(sections["Display"])
	_build_controls(sections["Controls"])
	_build_open_at(sections["When the app opens"])
	_build_identity(sections["Identity"])
	_build_storage(sections["Storage"])
	_build_about(sections["About"])


func _value(key: String) -> Variant:
	return UserSettings.get_value(key, path)


func _save(key: String, value: Variant) -> void:
	UserSettings.set_value(key, value, path)
	changed.emit(key, value)


func _build_you(box: VBoxContainer) -> void:
	var field := TextField.new()
	field.name = "DisplayName"
	field.label_text = "Display name"
	field.help_text = "Others in a space see this name."
	field.text = _value(UserSettings.DISPLAY_NAME)
	box.add_child(field)
	var edit := field.edit
	edit.max_length = 32
	var save := func(_t := "") -> void:
		var v := edit.text.strip_edges()
		if v == "":
			v = UserSettings.DEFAULTS[UserSettings.DISPLAY_NAME]
			edit.text = v
		if v != _value(UserSettings.DISPLAY_NAME):
			_save(UserSettings.DISPLAY_NAME, v)
	edit.text_submitted.connect(save)
	edit.focus_exited.connect(save)
	rows[UserSettings.DISPLAY_NAME] = edit
	var names := PackedStringArray()
	for n in AvatarCatalog.names():
		names.append(String(n).capitalize())
	var avatars := AvatarCatalog.names()
	var seg := SegmentedRow.new("Avatar", names, maxi(avatars.find(StringName(_value(UserSettings.AVATAR))), 0))
	seg.selected.connect(func(i: int) -> void: _save(UserSettings.AVATAR, String(avatars[i])))
	box.add_child(seg)
	rows[UserSettings.AVATAR] = seg


func _build_display(box: VBoxContainer) -> void:
	var th := SegmentedRow.new("Theme", UiTokens.SCHEME_LABELS, maxi(THEMES.find(_value(UserSettings.THEME)), 0))
	th.selected.connect(func(i: int) -> void: _save(UserSettings.THEME, THEMES[i]))
	box.add_child(th)
	rows[UserSettings.THEME] = th
	var sc := ToggleRow.new("Space colours", _value(UserSettings.SPACE_COLORS),
		"A space may tint buttons and links with its own colour.")
	sc.toggled.connect(func(on: bool) -> void: _save(UserSettings.SPACE_COLORS, on))
	box.add_child(sc)
	rows[UserSettings.SPACE_COLORS] = sc
	# Lines over the world (P1); the chat button still counts every message.
	var co := SegmentedRow.new("Chat over the world", ["All messages", "Mentions only", "Off"],
		maxi(CHAT_OVERLAYS.find(_value(UserSettings.CHAT_OVERLAY)), 0))
	co.name = "ChatOverlay"
	co.selected.connect(func(i: int) -> void: _save(UserSettings.CHAT_OVERLAY, CHAT_OVERLAYS[i]))
	box.add_child(co)
	rows[UserSettings.CHAT_OVERLAY] = co
	# Follows the OS text size until changed here (UserSettings.ui_scale).
	var size := SliderRow.new("UI size", Ui.MIN_SCALE, Ui.MAX_SCALE, 0.05, UserSettings.ui_scale(path))
	size.format = func(v: float) -> String: return "%.2fx" % v
	size.value_label.text = size.format.call(size.value)
	# Apply on release: resizing the UI under a dragging finger moves the slider.
	size.slider.drag_ended.connect(func(_c: bool) -> void: _save(UserSettings.UI_SCALE, size.value))
	size.slider.value_changed.connect(func(v: float) -> void:
		# Keys and gamepads (focus) save each step; a drag saves on release.
		if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and (UiStack.keyboard_nav or not size.slider.has_focus()):
			_save(UserSettings.UI_SCALE, v))
	box.add_child(size)
	rows[UserSettings.UI_SCALE] = size
	var g := SegmentedRow.new("Graphics quality", ["Auto", "Low", "Medium", "High"],
		maxi(GRAPHICS.find(_value(UserSettings.GRAPHICS)), 0))
	g.selected.connect(func(i: int) -> void: _save(UserSettings.GRAPHICS, GRAPHICS[i]))
	box.add_child(g)
	rows[UserSettings.GRAPHICS] = g
	var rs := SliderRow.new("Render scale", 0.5, 1.0, 0.05, _value(UserSettings.RENDER_SCALE))
	rs.format = func(v: float) -> String: return "%d%%" % roundi(v * 100.0)
	rs.value_label.text = rs.format.call(rs.value)
	rs.value_changed.connect(func(v: float) -> void: _save(UserSettings.RENDER_SCALE, v))
	box.add_child(rs)
	rows[UserSettings.RENDER_SCALE] = rs
	var fr := SegmentedRow.new("Frame rate", ["Auto", "30", "60", "Max"],
		maxi(FRAME_RATES.find(_value(UserSettings.FRAME_RATE)), 0))
	fr.selected.connect(func(i: int) -> void: _save(UserSettings.FRAME_RATE, FRAME_RATES[i]))
	box.add_child(fr)
	rows[UserSettings.FRAME_RATE] = fr
	var fps := ToggleRow.new("Show frame rate", _value(UserSettings.SHOW_FPS))
	fps.toggled.connect(func(on: bool) -> void: _save(UserSettings.SHOW_FPS, on))
	box.add_child(fps)
	rows[UserSettings.SHOW_FPS] = fps
	var m := SegmentedRow.new("Reduce motion", ["System", "On", "Off"],
		maxi(MOTION.find(_value(UserSettings.REDUCE_MOTION)), 0))
	m.selected.connect(func(i: int) -> void: _save(UserSettings.REDUCE_MOTION, MOTION[i]))
	box.add_child(m)
	rows[UserSettings.REDUCE_MOTION] = m


func _build_controls(box: VBoxContainer) -> void:
	var look := SliderRow.new("Look speed", 0.25, 2.0, 0.05, _value(UserSettings.LOOK_SPEED))
	look.format = func(v: float) -> String: return "%.2fx" % v
	look.value_label.text = look.format.call(look.value)
	look.value_changed.connect(func(v: float) -> void: _save(UserSettings.LOOK_SPEED, v))
	box.add_child(look)
	rows[UserSettings.LOOK_SPEED] = look
	var inv := ToggleRow.new("Invert look", _value(UserSettings.INVERT_LOOK), "Drag or push up to look down")
	inv.toggled.connect(func(on: bool) -> void: _save(UserSettings.INVERT_LOOK, on))
	box.add_child(inv)
	rows[UserSettings.INVERT_LOOK] = inv
	var follow := ToggleRow.new("Camera follows", _value(UserSettings.CAMERA_FOLLOWS),
		"The camera swings behind you while you walk with the touch stick or a gamepad")
	follow.name = "CameraFollows"
	follow.toggled.connect(func(on: bool) -> void: _save(UserSettings.CAMERA_FOLLOWS, on))
	box.add_child(follow)
	rows[UserSettings.CAMERA_FOLLOWS] = follow
	var portal := SliderRow.new("Portal countdown", 0.0, 3.0, 0.5, _value(UserSettings.PORTAL_DELAY))
	portal.format = func(v: float) -> String: return "Instant" if v <= 0.0 else "%.1f s" % v
	portal.value_label.custom_minimum_size.x = Ui.dp(64)
	portal.value_label.text = portal.format.call(portal.value)
	portal.value_changed.connect(func(v: float) -> void: _save(UserSettings.PORTAL_DELAY, v))
	box.add_child(portal)
	rows[UserSettings.PORTAL_DELAY] = portal
	if Platform.is_mobile() or DisplayServer.is_touchscreen_available():
		var buzz := ToggleRow.new("Vibration", _value(UserSettings.HAPTICS), "Light ticks on presses, portals and when someone says your name")
		buzz.name = "Haptics"
		buzz.toggled.connect(func(on: bool) -> void: _save(UserSettings.HAPTICS, on))
		box.add_child(buzz)
		rows[UserSettings.HAPTICS] = buzz
	if not Platform.is_mobile():
		var click := ToggleRow.new("Click to look", _value(UserSettings.CLICK_TO_LOOK),
			"Click the space to steer with the mouse. Esc gives the pointer back.")
		click.toggled.connect(func(on: bool) -> void: _save(UserSettings.CLICK_TO_LOOK, on))
		box.add_child(click)
		rows[UserSettings.CLICK_TO_LOOK] = click
	remap = RemapList.new(path)
	box.add_child(remap)


func _build_open_at(box: VBoxContainer) -> void:
	var seg := SegmentedRow.new("Show", ["Start page", "Last space"],
		maxi(OPEN_AT.find(_value(UserSettings.OPEN_AT_LAUNCH)), 0))
	seg.selected.connect(func(i: int) -> void: _save(UserSettings.OPEN_AT_LAUNCH, OPEN_AT[i]))
	box.add_child(seg)
	rows[UserSettings.OPEN_AT_LAUNCH] = seg


func _build_identity(box: VBoxContainer) -> void:
	var sep := ToggleRow.new("Separate identity for each server", _value(UserSettings.SEPARATE_IDENTITY),
		"Servers can't tell that you are the same person. Off: one identity everywhere.")
	sep.toggled.connect(func(on: bool) -> void: _save(UserSettings.SEPARATE_IDENTITY, on))
	box.add_child(sep)
	rows[UserSettings.SEPARATE_IDENTITY] = sep
	identities_label = Text.muted("")
	box.add_child(identities_label)


func _build_storage(box: VBoxContainer) -> void:
	cache_row = ListRow.make("Downloaded spaces", "", &"download")
	cache_row.name = "Cache"
	cache_row.clickable = false
	box.add_child(cache_row)
	var clear_cache := Button.new()
	clear_cache.name = "ClearCache"
	clear_cache.text = "Clear"
	clear_cache.tooltip_text = "Clear downloaded spaces"
	clear_cache.theme_type_variation = &"TextButton"
	clear_cache.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	clear_cache.pressed.connect(func() -> void:
		if runtime == null:
			return
		clear_cache.disabled = true
		runtime.clear_cache(func() -> void:
			clear_cache.disabled = false
			refresh()
			Snackbar.say("Downloaded spaces cleared", "", Callable(), Snackbar.SHORT)))
	cache_row.add_trailing(clear_cache)
	box.add_child(Text.wrapped("Spaces download again when you visit them. The open space is kept.", &"CaptionLabel"))
	var ask := ToggleRow.new("Ask before large downloads", _value(UserSettings.ASK_LARGE_DOWNLOADS),
		"On mobile data, spaces over 20 MB show their size first")
	ask.name = "AskLargeDownloads"
	ask.toggled.connect(func(on: bool) -> void: _save(UserSettings.ASK_LARGE_DOWNLOADS, on))
	box.add_child(ask)
	rows[UserSettings.ASK_LARGE_DOWNLOADS] = ask
	history_row = ListRow.make("History", "", &"history")
	history_row.name = "History"
	history_row.clickable = false
	box.add_child(history_row)
	var clear_history := Button.new()
	clear_history.name = "ClearHistory"
	clear_history.text = "Clear"
	clear_history.tooltip_text = "Clear all history"
	clear_history.theme_type_variation = &"FlatDangerButton"
	clear_history.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	clear_history.pressed.connect(confirm_clear_history)
	history_row.add_trailing(clear_history)


## Asks before clearing the history; there is no undo.
func confirm_clear_history() -> Dialog:
	dialog = Dialog.confirm("Clear all history?", "Recent spaces and their pictures are removed from this device. Bookmarks are kept.",
		"Clear", Dialog.Style.DANGER)
	dialog.chosen.connect(func(id: StringName, _t: String) -> void:
		if id != &"ok":
			return
		var places := get_tree().root.get_node_or_null(^"Places")
		if places:
			places.clear_history()
		refresh()
		Snackbar.say("History cleared", "", Callable(), Snackbar.SHORT))
	dialog.open()
	return dialog


func _build_about(box: VBoxContainer) -> void:
	var version := str(ProjectSettings.get_setting("application/config/version", ""))
	box.add_child(Text.muted("Version %s · Godot %s" % [version if version != "" else "dev", Engine.get_version_info().string]))
	var dev := ToggleRow.new("Developer tools", _value(UserSettings.DEV_TOOLS),
		"F3 or a three-finger tap cycles the debug panel: network, space and tools tabs.")
	dev.toggled.connect(func(on: bool) -> void: _save(UserSettings.DEV_TOOLS, on))
	box.add_child(dev)
	rows[UserSettings.DEV_TOOLS] = dev
	_build_crash_reports(box)
	var lic := ListRow.make("Licences", "Open-source software in this app", &"file-text")
	lic.name = "Licences"
	lic.add_chevron()
	lic.pressed.connect(open_licences)
	box.add_child(lic)
	if OS.is_debug_build():
		var kit := ListRow.make("UI kit gallery", "Every control in every state (debug builds)", &"layout-grid")
		kit.name = "Gallery"
		kit.add_chevron()
		kit.pressed.connect(open_gallery)
		box.add_child(kit)


## Settings > About > Licences, as a page over settings.
func open_licences() -> Control:
	var list := VBoxContainer.new()
	list.name = "LicenceList"
	for entry: Array in Licences.LIST:
		var row := ListRow.make(entry[0], "%s · %s" % [entry[1], entry[2]])
		row.clickable = false
		list.add_child(row)
	return PageStack.shared().push("Licences", list)


## The kit gallery (debug builds): every control in every state.
func open_gallery() -> Control:
	return PageStack.shared().push("UI kit gallery", KitGallery.new())


## Crash reports (CrashReporter) stay on this device unless the user names
## a server of their own to send them to.
func _build_crash_reports(box: VBoxContainer) -> void:
	var server := TextField.new()
	server.name = "CrashServer"
	server.label_text = "Report server"
	server.placeholder = "your-server.example"
	server.help_text = "A wsd server with crash reports turned on. Reports hold the app version, device model and the end of the app's log."
	server.keyboard = LineEdit.KEYBOARD_TYPE_URL
	server.text = _value(UserSettings.CRASH_SERVER)
	server.visible = _value(UserSettings.CRASH_REPORTS)
	var send := ToggleRow.new("Send crash reports", _value(UserSettings.CRASH_REPORTS),
		"Off: reports are only kept on this device.")
	send.name = "CrashReports"
	send.toggled.connect(func(on: bool) -> void:
		server.visible = on
		_save(UserSettings.CRASH_REPORTS, on))
	box.add_child(send)
	box.add_child(server)
	var save := func(_t := "") -> void:
		var v := server.text.strip_edges()
		if v != _value(UserSettings.CRASH_SERVER):
			_save(UserSettings.CRASH_SERVER, v)
	server.edit.text_submitted.connect(save)
	server.edit.focus_exited.connect(save)
	rows[UserSettings.CRASH_REPORTS] = send
	rows[UserSettings.CRASH_SERVER] = server.edit


## Two panes when wide; otherwise the section list or one section.
func _layout() -> void:
	if body == null:
		return
	two_pane = size.x >= Ui.dp(TWO_PANE_WIDTH)
	var one := two_pane or drilled  # a section shows
	nav_scroll.visible = two_pane or not drilled
	body_scroll.visible = one
	nav_scroll.custom_minimum_size.x = Ui.dp(NAV_WIDTH) if two_pane else 0.0
	nav_scroll.size_flags_horizontal = Control.SIZE_FILL if two_pane else Control.SIZE_EXPAND_FILL
	head_title.text = current if drilled and not two_pane else "Settings"
	for s: String in SECTIONS:
		(sections[s] as Control).visible = s == current
		(_section_titles[s] as Control).visible = two_pane  # the header names it otherwise
		var row := _nav_rows[s] as ListRow
		row.selected = two_pane and s == current
		(row.trailing.get_node(^"Chevron") as Control).visible = not two_pane
	# Content stops at MAX_BODY_WIDTH on big screens and keeps to the left.
	var room := size.x - Ui.dp(32) - (Ui.dp(NAV_WIDTH + 16) if two_pane else 0.0)
	var capped := room > Ui.dp(MAX_BODY_WIDTH)
	body.custom_minimum_size.x = Ui.dp(MAX_BODY_WIDTH) if capped else 0.0
	body.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN if capped else Control.SIZE_EXPAND_FILL
