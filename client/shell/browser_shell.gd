class_name BrowserShell
extends Control
## The browser chrome (plan M2.8): address bar with back, forward and reload,
## a loading screen (thumbnail, title, progress) and error pages. Built in
## code so it has no scene file to keep in sync; it only talks to a
## SpaceRuntime through its signals and methods.

## The person is typing in the address bar (true) or stopped (false).
signal typing_changed(typing: bool)
## Home: back to the start page (plan M6.10).
signal home_requested
## Ctrl+H or the history entry: open the history sheet (plan M6.1).
signal history_requested

const ERROR_TEXT := {
	"bad_address": ["That isn't an address", "Check the address and try again."],
	"not_secure": ["Not secure", "Plain http:// is only allowed on your local network. Use https://."],
	"not_found": ["Space not found", "There is no space at this address."],
	"network": ["Can't reach the server", "Check your connection, or the server may be down."],
	"http_error": ["The server had a problem", ""],
	"too_large": ["This space is too large", "It is over the size this device can load."],
	"update_needed": ["Update needed", "This space needs a newer version of Webspace."],
	"invalid_manifest": ["This space is broken", "Its space.json could not be read."],
	"too_many_redirects": ["Too many redirects", "The server keeps sending the browser elsewhere."],
	"download": ["Download failed", ""],
	"load": ["The space could not be loaded", ""],
}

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
var loading_bar: ProgressBar
var loading_thumb: TextureRect
var error_panel: PanelContainer
var error_title: Label
var error_message: Label
var retry_button: Button
var portal_card: PortalCard

var _failed_address := ""


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_bar()
	_build_loading()
	_build_error()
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
	portal_card.attach(rt)
	_update_buttons()


## Fills the address bar without navigating (deep link, start-up).
func show_address(url: String) -> void:
	address.text = url
	_update_badge(url)


func _build_bar() -> void:
	bar = HBoxContainer.new()
	bar.name = "Bar"
	bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE, Control.PRESET_MODE_MINSIZE, 8)
	bar.add_theme_constant_override("separation", 4)
	add_child(bar)
	back_button = IconButton.make(&"chevron-left", "Back (Alt+Left)", func() -> void: runtime.back())
	forward_button = IconButton.make(&"chevron-right", "Forward (Alt+Right)", func() -> void: runtime.forward())
	reload_button = IconButton.make(&"rotate-cw", "Reload (F5)", func() -> void: runtime.reload())
	home_button = IconButton.make(&"house", "Home", func() -> void: home_requested.emit())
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
	var on := Places.toggle_bookmark(a, String(runtime.current_manifest.get("title", "")))
	Toast.say(self, "Bookmark added" if on else "Bookmark removed")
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
	loading_bar = ProgressBar.new()
	loading_bar.custom_minimum_size = Vector2(320, 0)
	loading_bar.max_value = 1.0
	box.add_child(loading_bar)


func _build_error() -> void:
	error_panel = _centered_panel("Error")
	var box := error_panel.get_child(0) as VBoxContainer
	error_title = Label.new()
	error_title.add_theme_font_size_override("font_size", 24)
	error_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(error_title)
	error_message = Label.new()
	error_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	error_message.custom_minimum_size = Vector2(360, 0)
	error_message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(error_message)
	retry_button = Button.new()
	retry_button.text = "Try again"
	retry_button.pressed.connect(func() -> void: runtime.open(_failed_address))
	box.add_child(retry_button)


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
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	if k.keycode == KEY_F5:
		runtime.reload()
	elif k.alt_pressed and k.keycode == KEY_LEFT:
		runtime.back()
	elif k.alt_pressed and k.keycode == KEY_RIGHT:
		runtime.forward()
	elif (k.ctrl_pressed or k.meta_pressed) and k.keycode == KEY_L:
		address.grab_focus()
	elif (k.ctrl_pressed or k.meta_pressed) and k.keycode == KEY_D:
		toggle_bookmark()
	elif (k.ctrl_pressed or k.meta_pressed) and k.keycode == KEY_H:
		history_requested.emit()
	else:
		return
	get_viewport().set_input_as_handled()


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
	if loading:
		error_panel.visible = false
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
	show_address(url)
	loading_title.text = manifest.get("title", "")


func _on_thumbnail(path: String) -> void:
	var img := Image.load_from_file(path)
	if img and not img.is_empty():
		loading_thumb.texture = ImageTexture.create_from_image(img)


func _on_loaded(url: String, _manifest: Dictionary, _root: Node3D, _spawn: Transform3D, _info: SpaceInfo) -> void:
	if url != "":
		show_address(url)
	error_panel.visible = false
	loading_panel.visible = false
	_update_buttons()
	_update_star()


func _on_failed(kind: String, message: String, url: String) -> void:
	_failed_address = url if url != "" else address.text
	if url != "":
		show_address(url)
	var texts: Array = ERROR_TEXT.get(kind, ["Couldn't open this space", ""])
	error_title.text = texts[0]
	var detail: String = texts[1]
	error_message.text = (detail + "\n" + message).strip_edges() if detail != "" else message
	retry_button.visible = kind in ["network", "http_error", "download", "not_found"]
	loading_panel.visible = false
	Motion.show(error_panel, Motion.Kind.FADE)
	_update_buttons()


func _update_badge(url: String) -> void:
	secure_badge.visible = url.begins_with("http://")


func _update_buttons() -> void:
	if runtime == null or runtime.history == null:
		return
	back_button.disabled = not runtime.history.can_back()
	forward_button.disabled = not runtime.history.can_forward()
	reload_button.disabled = runtime.current_url == ""
	_update_star()
