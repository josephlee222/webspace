class_name BrowserShell
extends Control
## The browser chrome (plan M2.8): address bar with back, forward and reload,
## a loading screen (thumbnail, title, progress) and error pages (ErrorPage,
## plan M6.16). Built in
## code so it has no scene file to keep in sync; it only talks to a
## SpaceRuntime through its signals and methods.

## The person is typing in the address bar (true) or stopped (false).
signal typing_changed(typing: bool)
## Home: back to the start page (plan M6.10).
signal home_requested
## Ctrl+H or the history entry: open the history sheet (plan M6.1).
signal history_requested
## The Settings command (⋯ menu on phones; Ctrl+comma). `section` is a
## settings section to open at ("storage"), or "".
signal settings_requested(section: String)
## ⋯ on larger screens: the app menu (main's AppMenu). Phones open the
## address sheet instead.
signal menu_requested

var runtime: SpaceRuntime

var address: LineEdit
var bar: HBoxContainer
var back_button: IconButton
var forward_button: IconButton
var reload_button: IconButton
var home_button: IconButton
var star_button: IconButton
var suggest: AddressSuggest
var secure_badge: Label
var loading_panel: PanelContainer
var loading_title: Label
var loading_bar: ProgressRing
var loading_thumb: TextureRect
var error_page: ErrorPage
var portal_card: PortalCard
## Phones (plan M6.11): the space's title and host in place of the address
## field; a tap opens the address sheet.
var title_pill: Card
var pill_title: Label
var pill_host: Label
var pill_lock: TextureRect
var menu_button: IconButton
var address_sheet: AddressSheet
var compact := false

var _title := ""


func _ready() -> void:
	Ui.colors_changed.connect(_on_colors_changed)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_bar()
	_build_address_sheet()
	_build_loading()
	error_page = ErrorPage.new()
	add_child(error_page)
	error_page.home_requested.connect(func() -> void: home_requested.emit())
	error_page.settings_requested.connect(func(section: String) -> void: settings_requested.emit(section))
	error_page.edit_address_requested.connect(edit_address)
	portal_card = PortalCard.new()
	add_child(portal_card)
	Places.changed.connect(_update_star)
	if runtime:
		attach(runtime)


func attach(rt: SpaceRuntime) -> void:
	runtime = rt
	if not is_node_ready():
		return
	rt.state_changed.connect(_on_state)
	rt.progress.connect(_on_progress)
	rt.resolved.connect(_on_resolved)
	rt.thumbnail_ready.connect(_on_thumbnail)
	rt.loaded.connect(_on_loaded)
	rt.failed.connect(_on_failed)
	error_page.attach(rt)
	portal_card.attach(rt)
	_update_buttons()


## Fills the address bar without navigating (deep link, start-up).
func show_address(url: String) -> void:
	address.text = url
	_update_badge(url)
	_update_pill()


func _build_bar() -> void:
	bar = HBoxContainer.new()
	bar.name = "Bar"
	bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE, Control.PRESET_MODE_MINSIZE, 8)
	bar.add_theme_constant_override("separation", 4)
	add_child(bar)
	back_button = IconButton.make(&"chevron-left", Commands.tooltip(&"back"), func() -> void: runtime.back())
	forward_button = IconButton.make(&"chevron-right", Commands.tooltip(&"forward"), func() -> void: runtime.forward())
	reload_button = IconButton.make(&"rotate-cw", Commands.tooltip(&"reload"), func() -> void: runtime.reload())
	home_button = IconButton.make(&"house", Commands.tooltip(&"home"), func() -> void: home_requested.emit())
	for b in [back_button, forward_button, reload_button, home_button]:
		bar.add_child(b)
	secure_badge = Label.new()
	secure_badge.name = "NotSecure"
	secure_badge.text = "Not secure"
	secure_badge.add_theme_color_override("font_color", Color(1.0, 0.75, 0.3))
	secure_badge.visible = false
	bar.add_child(secure_badge)
	address = LineEdit.new()
	address.name = "Address"
	address.placeholder_text = "Type a space address, e.g. 192.168.1.20:8080/plaza"
	address.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	address.select_all_on_focus = true
	address.clear_button_enabled = true
	address.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_URL
	address.text_submitted.connect(_on_submit)
	address.focus_entered.connect(func() -> void: typing_changed.emit(true))
	address.focus_exited.connect(func() -> void: typing_changed.emit(false))
	bar.add_child(address)
	suggest = AddressSuggest.new()
	add_child(suggest)
	suggest.attach(address)
	suggest.chosen.connect(func(a: String) -> void:
		address.release_focus()
		runtime.open(a))
	star_button = IconButton.make(&"star", "Bookmark this space (Ctrl+D)", toggle_bookmark)
	bar.add_child(star_button)
	_build_pill()
	menu_button = IconButton.make(&"ellipsis", "Menu (Esc)", func() -> void:
		if compact:
			address_sheet.open(address.text, false)
		else:
			menu_requested.emit())
	menu_button.name = "Menu"
	menu_button.style = &"ChipButton"
	bar.add_child(menu_button)
	set_compact(false)


func _build_pill() -> void:
	title_pill = Card.new()
	title_pill.name = "TitlePill"
	title_pill.theme_type_variation = &"ChipCard"
	title_pill.mouse_filter = Control.MOUSE_FILTER_STOP
	title_pill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_pill.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	title_pill.accessibility_name = "Address"
	title_pill.pressed.connect(func() -> void: address_sheet.open(address.text, true))
	title_pill.resized.connect(_update_pill)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", roundi(Ui.dp(8)))
	title_pill.add_child(row)
	pill_lock = TextureRect.new()
	pill_lock.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill_lock.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	pill_lock.modulate = Ui.color(&"muted")
	row.add_child(pill_lock)
	pill_title = Label.new()
	pill_title.theme_type_variation = &"TitleLabel"
	pill_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(pill_title)
	pill_host = Label.new()
	pill_host.theme_type_variation = &"MutedLabel"
	pill_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pill_host.clip_text = true
	pill_host.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(pill_host)
	bar.add_child(title_pill)
	bar.move_child(title_pill, address.get_index())


func _build_address_sheet() -> void:
	address_sheet = AddressSheet.new()
	add_child(address_sheet)
	address_sheet.submitted.connect(func(a: String) -> void: runtime.open(a))
	address_sheet.typing_changed.connect(func(t: bool) -> void: typing_changed.emit(t))
	address_sheet.command.connect(_on_command)


func _on_command(id: StringName) -> void:
	match id:
		&"forward":
			runtime.forward()
		&"reload":
			runtime.reload()
		&"bookmark":
			toggle_bookmark()
		&"home":
			home_requested.emit()
		&"settings":
			settings_requested.emit("")


## Phone layout: Back, the title pill and ⋯; the rest moves to the sheet.
func set_compact(on: bool) -> void:
	compact = on
	for c: Control in [forward_button, reload_button, home_button, star_button, address]:
		c.visible = not on
	secure_badge.visible = not on and address.text.begins_with("http://")
	title_pill.visible = on
	menu_button.style = &"ChipButton" if on else &"FlatButton"
	if not on and address_sheet:
		address_sheet.close()
	_update_pill()


func _update_pill() -> void:
	if title_pill == null:
		return
	var url := address.text
	var host := url.get_slice("://", 1).get_slice("/", 0) if "://" in url else url.get_slice("/", 0)
	pill_title.text = _title
	pill_title.visible = _title != ""
	# A trimmed label measures zero wide; give the title its width, up to
	# 60% of the pill, and let the host take what is left.
	var font := pill_title.get_theme_font(&"font")
	var want := font.get_string_size(_title, HORIZONTAL_ALIGNMENT_LEFT, -1, pill_title.get_theme_font_size(&"font_size")).x
	pill_title.custom_minimum_size.x = minf(want + 1.0, maxf(title_pill.size.x * 0.6, Ui.dp(80)))
	pill_host.text = host if _title != "" else url
	var secure := not url.begins_with("http://")
	pill_lock.texture = Ui.icon(&"lock", 14) if secure else Ui.icon(&"lock-open", 14)
	pill_lock.modulate = Ui.color(&"muted") if secure else Ui.color(&"warn")


## The address to bookmark: what the bar shows (it keeps a #spawn the
## person typed) when it is the open space, else the open space's URL.
func bookmark_address() -> String:
	if runtime == null or runtime.current_url == "":
		return ""
	var shown := address.text.strip_edges()
	if shown.get_slice("#", 0) == runtime.current_url.get_slice("#", 0):
		return shown
	return runtime.current_url


## Ctrl+D and the star: adds or removes the open space's bookmark.
func toggle_bookmark() -> void:
	var a := bookmark_address()
	if a == "":
		return
	var t := String(runtime.current_manifest.get("title", ""))
	var on := Places.toggle_bookmark(a, t)
	if on:
		Snackbar.say("Bookmark added", "", Callable(), Snackbar.SHORT, true)
	else:
		Snackbar.say("Bookmark removed", "Undo", func() -> void:
			if not Places.is_bookmarked(a):
				Places.toggle_bookmark(a, t)
			_update_star(), Snackbar.LONG, true)
	_update_star()


func _update_star() -> void:
	if star_button == null:
		return
	var a := bookmark_address()
	star_button.disabled = a == ""
	var on := Places.is_bookmarked(a)
	star_button.modulate = Ui.color(&"warn") if on else Color.WHITE
	star_button.tooltip_text = "Remove bookmark (Ctrl+D)" if on else "Bookmark this space (Ctrl+D)"


func _build_loading() -> void:
	loading_panel = _centered_panel("Loading")
	var box := loading_panel.get_child(0) as VBoxContainer
	loading_thumb = TextureRect.new()
	loading_thumb.custom_minimum_size = Vector2(320, 180)
	loading_thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	loading_thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	box.add_child(loading_thumb)
	loading_title = Label.new()
	loading_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(loading_title)
	loading_bar = ProgressRing.new()
	loading_bar.name = "Progress"
	loading_bar.size_dp = 40.0
	loading_bar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(loading_bar)


func _centered_panel(panel_name: String) -> PanelContainer:
	var center := CenterContainer.new()
	center.name = panel_name + "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := PanelContainer.new()
	panel.name = panel_name
	panel.visible = false
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	return panel


func _unhandled_key_input(event: InputEvent) -> void:
	if run_command(Commands.match_event(event)):
		get_viewport().set_input_as_handled()


## Runs one of the browser's commands (Commands.LIST); false if `id` isn't
## one of them (main runs the rest).
func run_command(id: StringName) -> bool:
	match id:
		&"back":
			runtime.back()
		&"forward":
			runtime.forward()
		&"reload":
			runtime.reload()
		&"focus_address":
			edit_address(address.text)
		&"bookmark":
			toggle_bookmark()
		&"history":
			history_requested.emit()
		&"settings":
			settings_requested.emit("")
		_:
			return false
	return true


func _on_submit(text: String) -> void:
	address.release_focus()
	if text.strip_edges() != "":
		runtime.open(text.strip_edges())


func _on_state(s: SpaceRuntime.State) -> void:
	var loading := s in [SpaceRuntime.State.RESOLVING, SpaceRuntime.State.DOWNLOADING, SpaceRuntime.State.LOADING]
	if loading and not loading_panel.visible:
		Motion.show(loading_panel, Motion.Kind.POP, Motion.STANDARD)
	elif not loading:
		loading_panel.visible = false
	if s == SpaceRuntime.State.RESOLVING:
		loading_title.text = "Finding space…"
		loading_thumb.texture = null
	elif s == SpaceRuntime.State.LOADING:
		loading_title.text = loading_title.text.trim_suffix(" · building")  + " · building"
	_update_buttons()


func _on_progress(fraction: float) -> void:
	loading_bar.indeterminate = fraction < 0.0
	if fraction >= 0.0:
		loading_bar.value = fraction


func _on_resolved(url: String, manifest: Dictionary) -> void:
	_title = String(manifest.get("title", ""))
	show_address(url)
	loading_title.text = _title


func _on_thumbnail(path: String) -> void:
	var img := Image.load_from_file(path)
	if img and not img.is_empty():
		loading_thumb.texture = ImageTexture.create_from_image(img)


func _on_loaded(url: String, manifest: Dictionary, _root: Node3D, _spawn: Transform3D, _info: SpaceInfo) -> void:
	_title = String(manifest.get("title", ""))
	if url != "":
		show_address(url)
	else:
		_update_pill()
	loading_panel.visible = false
	_update_buttons()
	_update_star()


func _on_failed(_kind: String, _message: String, url: String) -> void:
	if url != "":
		show_address(url)
	loading_panel.visible = false
	_update_buttons()


## Puts `text` in the address field to fix: the sheet on phones, the bar
## otherwise.
func edit_address(text: String) -> void:
	address.text = text
	if compact:
		address_sheet.open(text, true)
	else:
		address.grab_focus()
		address.select_all()


func _update_badge(url: String) -> void:
	secure_badge.visible = url.begins_with("http://") and not compact


func _update_buttons() -> void:
	if runtime == null or runtime.history == null:
		return
	back_button.disabled = not runtime.history.can_back()
	forward_button.disabled = not runtime.history.can_forward()
	reload_button.disabled = runtime.current_url == ""
	address_sheet.set_enabled(&"forward", runtime.history.can_forward())
	address_sheet.set_enabled(&"reload", runtime.current_url != "")
	address_sheet.set_enabled(&"bookmark", runtime.current_url != "")
	address_sheet.set_enabled(&"share", runtime.current_url != "")
	_update_star()


func _on_colors_changed() -> void:
	if pill_lock:
		_update_pill()
	_update_star()
