class_name BrowserShell
extends Control
## The browser chrome (plan M2.8): address bar with back, forward and reload,
## a loading card (thumbnail, title, progress) and error pages (ErrorPage,
## plan M6.16). Built in code from the UI kit (U2), so it has no scene file
## to keep in sync; it only talks to a SpaceRuntime through its signals and
## methods.

## The person is typing in the address bar (true) or stopped (false).
signal typing_changed(typing: bool)
## Home: back to the start page (plan M6.10).
signal home_requested
## Ctrl+H or the history entry: open the history sheet (plan M6.1).
signal history_requested
## The Settings command (⋯ menu on phones; Ctrl+comma). `section` is a
## settings section to open at ("storage"), or "".
signal settings_requested(section: String)
## ⋯ on larger screens: the app menu (MenuScreen). Phones open the
## address sheet instead.
signal menu_requested

var runtime: SpaceRuntime

var address: TextField
var bar: HBoxContainer
var back_button: IconButton
var forward_button: IconButton
var reload_button: IconButton
var home_button: IconButton
var star_button: IconButton
var suggest: SuggestList
var secure_badge: StatusChip
var loading_panel: Card
var loading_title: Label
var loading_host: Label
var loading_bar: LinearProgress
var loading_thumb: Thumbnail
var error_page: ErrorPage
var portal_card: PortalCard
## Phones (plan M6.11): the space's title and host in place of the address
## field; a tap opens the address sheet.
var title_pill: Card
var pill_title: Label
var pill_host: Label
var pill_lock: TextureRect
var menu_button: IconButton
## The phone's address sheet (a Screen, opened through the Router).
var address_sheet: AddressScreen:
	get:
		return Router.screen(&"address")
var _sheet_model: AddressModel
var compact := false

var _title := ""

## Loading card width in dp (the picture is 16:9 above the text).
const LOADING_W := 320.0
## Widest the phone title pill grows (dp); it is as wide as its text up to this.
const PILL_MAX_DP := 300.0
## Phones draw Back, the pill and ⋯ this tall; they still take taps over
## Ui.MIN_TOUCH (P1).
const TOP_ROW_COMPACT_DP := 40.0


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


## Whether `url` is sent unencrypted (a LAN or test server over http://).
static func is_insecure(url: String) -> bool:
	return url.begins_with("http://")


func _build_bar() -> void:
	bar = HBoxContainer.new()
	bar.name = "Bar"
	bar.theme_type_variation = &"SnugHBox"
	bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE, Control.PRESET_MODE_MINSIZE, 8)
	add_child(bar)
	back_button = IconButton.make(&"chevron-left", Commands.tooltip(&"back"), func() -> void: runtime.back())
	forward_button = IconButton.make(&"chevron-right", Commands.tooltip(&"forward"), func() -> void: runtime.forward())
	reload_button = IconButton.make(&"rotate-cw", Commands.tooltip(&"reload"), func() -> void: runtime.reload())
	home_button = IconButton.make(&"house", Commands.tooltip(&"home"), func() -> void: home_requested.emit())
	for b in [back_button, forward_button, reload_button, home_button]:
		bar.add_child(b)
	secure_badge = StatusChip.make("Not secure", &"lock-open", &"warn")
	secure_badge.name = "NotSecure"
	secure_badge.tooltip_text = "This space is sent unencrypted (http://)"
	secure_badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	secure_badge.visible = false
	bar.add_child(secure_badge)
	address = TextField.new()
	address.name = "Address"
	address.edit_style = &"AddressEdit"
	address.leading_icon = &"search"
	address.placeholder = "Type a space address, e.g. 192.168.1.20:8080/plaza"
	address.edit.accessibility_name = "Address"
	address.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	address.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	address.keyboard = TextField.KEYBOARD_URL
	address.submitted.connect(_on_submit)
	address.edit.focus_entered.connect(func() -> void: typing_changed.emit(true))
	address.edit.focus_exited.connect(func() -> void: typing_changed.emit(false))
	bar.add_child(address)
	suggest = SuggestList.new()
	add_child(suggest)
	suggest.attach(address.edit, AddressModel.suggest)
	suggest.chosen.connect(func(a: String) -> void:
		address.edit.release_focus()
		open_typed(a))
	star_button = IconButton.make(&"star", "Bookmark this space (Ctrl+D)", toggle_bookmark)
	bar.add_child(star_button)
	_build_pill()
	menu_button = IconButton.make(&"ellipsis", "Menu (Esc)", func() -> void:
		if compact:
			open_address_sheet(false)
		else:
			menu_requested.emit())
	menu_button.name = "Menu"
	menu_button.style = &"ChipButton"
	bar.add_child(menu_button)
	set_compact(false)


func _build_pill() -> void:
	title_pill = Card.new()
	title_pill.name = "TitlePill"
	title_pill.theme_type_variation = &"PillCard"
	title_pill.mouse_filter = Control.MOUSE_FILTER_STOP
	# As wide as its text (see _update_pill), so it never crowds Back or ⋯.
	title_pill.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	title_pill.custom_minimum_size.y = Ui.dp(TOP_ROW_COMPACT_DP)
	title_pill.accessibility_name = "Address"
	title_pill.pressed.connect(open_address_sheet.bind(true))
	var row := HBoxContainer.new()
	row.theme_type_variation = &"SnugHBox"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_pill.add_child(row)
	pill_lock = TextureRect.new()
	pill_lock.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill_lock.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	pill_lock.modulate = Ui.color(&"muted")
	row.add_child(pill_lock)
	# Two lines: the space's name over its address.
	var lines := VBoxContainer.new()
	lines.name = "Lines"
	lines.theme_type_variation = &"FlushVBox"
	lines.alignment = BoxContainer.ALIGNMENT_CENTER
	lines.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(lines)
	pill_title = Text.line("", &"HeadingLabel")
	pill_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lines.add_child(pill_title)
	pill_host = Text.line("", &"CaptionLabel")
	pill_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lines.add_child(pill_host)
	bar.add_child(title_pill)
	bar.move_child(title_pill, address.get_index())
	bar.resized.connect(_update_pill)


## The sheet's commands go to main.run_command like shortcuts (main
## connects AddressModel.command); typed addresses come back here.
func _build_address_sheet() -> void:
	_sheet_model = Router.model(&"address")
	_sheet_model.submitted.connect(open_typed)
	_sheet_model.typing_changed.connect(typing_changed.emit)


## Phones: the address sheet, to type (`typing`, the keyboard comes up) or
## for the commands (⋯).
func open_address_sheet(typing: bool, text := address.text) -> void:
	Router.open(&"address", {address = text, typing = typing})


## Opens what was typed in an address field: an about: page (the field
## goes back to the open space's address), else a space.
func open_typed(text: String) -> void:
	text = text.strip_edges()
	if text == "":
		return
	if Router.open_uri(text):
		show_address(runtime.current_url)
	else:
		runtime.open(text)


## Phone layout: Back, the title pill and ⋯; the rest moves to the sheet.
func set_compact(on: bool) -> void:
	compact = on
	for c: Control in [forward_button, reload_button, home_button, star_button, address]:
		c.visible = not on
	secure_badge.visible = not on and is_insecure(address.text)
	title_pill.visible = on
	# Over the world on phones the buttons need their own disc to be seen,
	# and are drawn smaller (touch areas stay 48 dp, so the row spaces them
	# a little further apart).
	back_button.style = &"RoundChipButton" if on else &"FlatButton"
	menu_button.style = &"RoundChipButton" if on else &"FlatButton"
	var side := TOP_ROW_COMPACT_DP if on else Ui.MIN_TOUCH
	back_button.size_dp = side
	menu_button.size_dp = side
	bar.theme_type_variation = &"" if on else &"SnugHBox"
	if not on:
		Router.close(&"address")
	_update_pill()


func _update_pill() -> void:
	if title_pill == null:
		return
	title_pill.custom_minimum_size.y = Ui.dp(TOP_ROW_COMPACT_DP)  # follows UI size
	var url := address.text
	var host := url.get_slice("://", 1).get_slice("/", 0) if "://" in url else url.get_slice("/", 0)
	pill_title.text = _title
	pill_title.visible = _title != ""
	pill_host.text = host if _title != "" else url
	var secure := not is_insecure(url)
	pill_lock.texture = Ui.icon(&"lock", 14) if secure else Ui.icon(&"lock-open", 14)
	pill_lock.modulate = Ui.color(&"muted") if secure else Ui.color(&"warn")
	# Trimmed labels measure zero wide, so give the lines their text's width,
	# up to PILL_MAX_DP and what the bar has left beside Back and ⋯.
	var want := maxf(_text_width(pill_title) if pill_title.visible else 0.0, _text_width(pill_host))
	var cap := Ui.dp(PILL_MAX_DP)
	if bar.size.x > 0.0:
		var others := 0.0
		for c: Control in bar.get_children():
			if c.visible and c != title_pill:
				others += c.get_combined_minimum_size().x + bar.get_theme_constant(&"separation")
		var chrome := title_pill.get_combined_minimum_size().x - pill_title.get_parent_control().custom_minimum_size.x
		cap = minf(cap, bar.size.x - others - chrome)
	pill_title.get_parent_control().custom_minimum_size.x = maxf(minf(want + 1.0, cap), Ui.dp(48))


static func _text_width(l: Label) -> float:
	var font := l.get_theme_font(&"font")
	return font.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x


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


## The loading card (U2): the space's picture (its tint until the
## thumbnail arrives), title and host, and a progress bar that sweeps while
## the size is unknown.
func _build_loading() -> void:
	var center := CenterContainer.new()
	center.name = "LoadingCenter"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	loading_panel = Card.new()
	loading_panel.name = "Loading"
	loading_panel.clickable = false
	loading_panel.visible = false
	center.add_child(loading_panel)
	var box := VBoxContainer.new()
	box.theme_type_variation = &"FlushVBox"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	loading_panel.add_child(box)
	loading_thumb = Thumbnail.new()
	loading_thumb.name = "Picture"
	loading_thumb.top_only = true
	loading_thumb.custom_minimum_size = Vector2(Ui.dp(LOADING_W), Ui.dp(LOADING_W * 9.0 / 16.0))
	box.add_child(loading_thumb)
	var pad := MarginContainer.new()
	pad.theme_type_variation = &"Pad16"
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(pad)
	var lines := VBoxContainer.new()
	lines.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pad.add_child(lines)
	loading_title = Text.line("", &"TitleLabel")
	loading_title.name = "Title"
	lines.add_child(loading_title)
	loading_host = Text.line("", &"CaptionLabel")
	loading_host.name = "Host"
	lines.add_child(loading_host)
	loading_bar = LinearProgress.new()
	loading_bar.name = "Progress"
	loading_bar.indeterminate = true
	lines.add_child(loading_bar)
	Ui.scale_changed.connect(func(_s: float) -> void:
		loading_thumb.custom_minimum_size = Vector2(Ui.dp(LOADING_W), Ui.dp(LOADING_W * 9.0 / 16.0)))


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
	address.edit.release_focus()
	if text.strip_edges() != "":
		open_typed(text)


func _on_state(s: SpaceRuntime.State) -> void:
	var loading := s in [SpaceRuntime.State.RESOLVING, SpaceRuntime.State.DOWNLOADING, SpaceRuntime.State.LOADING]
	if loading and not loading_panel.visible:
		Motion.show(loading_panel, Motion.Kind.POP, Motion.STANDARD)
	elif not loading:
		loading_panel.visible = false
	if s == SpaceRuntime.State.RESOLVING:
		loading_title.text = "Finding space…"
		loading_host.text = ""
		loading_thumb.texture = null
		loading_thumb.loading = false
		loading_thumb.tint = Color(0, 0, 0, 0)
		loading_bar.indeterminate = true
	elif s == SpaceRuntime.State.LOADING:
		loading_host.text = loading_host.text.trim_suffix(" · building") + " · building"
	_update_buttons()


func _on_progress(fraction: float) -> void:
	loading_bar.indeterminate = fraction < 0.0
	if fraction >= 0.0:
		loading_bar.value = fraction


func _on_resolved(url: String, manifest: Dictionary) -> void:
	_title = String(manifest.get("title", ""))
	show_address(url)
	loading_title.text = _title if _title != "" else Places.host_of(url)
	loading_host.text = Places.host_of(url)
	loading_thumb.tint = Places.tint(url)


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
		open_address_sheet(true, text)
	else:
		address.edit.grab_focus()
		address.edit.select_all()


func _update_badge(url: String) -> void:
	var insecure := is_insecure(url)
	secure_badge.visible = insecure and not compact
	address.leading_icon = &"search" if url == "" else (&"lock-open" if insecure else &"lock")


func _update_buttons() -> void:
	if runtime == null or runtime.history == null:
		return
	back_button.disabled = not runtime.history.can_back()
	forward_button.disabled = not runtime.history.can_forward()
	reload_button.disabled = runtime.current_url == ""
	_sheet_model.set_enabled(&"forward", runtime.history.can_forward())
	_sheet_model.set_enabled(&"reload", runtime.current_url != "")
	_sheet_model.set_enabled(&"bookmark", runtime.current_url != "")
	_sheet_model.set_enabled(&"share", runtime.current_url != "")
	_update_star()


func _on_colors_changed() -> void:
	if pill_lock:
		_update_pill()
	_update_star()
