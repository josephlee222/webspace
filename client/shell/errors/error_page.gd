class_name ErrorPage
extends Control
## The page shown when a space can't open (plan M6.16): an icon in the
## problem's colour, a title, one sentence that names the host and says what
## to do, up to two buttons and a "Details" banner that can be copied. Texts
## come from ErrorCatalog; this only lays them out and runs the buttons.
## Built from the kit (U4): a Thumbnail icon disc, Text styles, a Banner.
##
## Kinds marked retry (network, download) try again by themselves: a cheap
## probe of the server (default: an HTTP HEAD on a worker thread) runs with
## back-off, and the space re-opens once the server answers.

## Buttons the page can't run itself.
signal home_requested
signal settings_requested(section: String)
signal edit_address_requested(address: String)

## Seconds between automatic retries; the last one repeats.
const BACKOFF: PackedFloat32Array = [2.0, 4.0, 8.0, 15.0, 30.0]
const NARROW := 520.0  # dp: buttons stack below this width
const DISC_DP := 72.0
const ICON_DP := 36.0

var runtime: SpaceRuntime
## func(address: String, done: Callable) -> void; calls done(reachable: bool).
var probe: Callable = _http_probe
## func() -> PackedStringArray: addresses a mistyped one may have meant.
var candidates: Callable = _known_addresses

var info: Dictionary = {}  # ErrorCatalog.describe() of the shown problem
var address := ""
var icon_disc: Thumbnail
var title_label: Label
var text_label: Label
var buttons: BoxContainer
var details_button: Button
## The details (error code, host, message) and its Copy action.
var details: Banner
var details_label: Label
var retry_label: Label
var copy_button: Button

var _attempt := 0
var _wait := 0.0
var _probing := false
var _shade: ColorRect


func _init() -> void:
	name = "ErrorPage"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_shade = ColorRect.new()
	var shade := _shade
	shade.color = Color(Ui.color(&"bg"), 0.92)
	Ui.colors_changed.connect(_on_colors_changed)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)
	var scroll := ScrollContainer.new()
	scroll.follow_focus = true
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(scroll)
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(center)
	var box := VBoxContainer.new()
	box.name = "Box"
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.theme_type_variation = &"LooseVBox"
	center.add_child(box)

	icon_disc = Thumbnail.make(Color(0, 0, 0, 0), DISC_DP * 0.5)
	icon_disc.name = "Icon"
	icon_disc.fallback_icon_dp = ICON_DP
	icon_disc.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(icon_disc)
	title_label = Text.wrapped("", &"HeadingLabel")
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title_label)
	text_label = Text.wrapped("", &"MutedLabel")
	text_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(text_label)
	retry_label = Text.caption("")
	retry_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	retry_label.visible = false
	box.add_child(retry_label)
	buttons = BoxContainer.new()
	buttons.name = "Buttons"
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(buttons)
	details_button = Button.new()
	details_button.name = "Details"
	details_button.text = "Details"
	details_button.theme_type_variation = &"TextButton"
	details_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	details_button.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	details_button.toggle_mode = true
	details_button.toggled.connect(func(on: bool) -> void:
		details.visible = on
		_refresh_look())
	box.add_child(details_button)
	details = Banner.make(Banner.Kind.INFO, "", ErrorCatalog.ACTIONS.copy_details)
	details.name = "DetailsBanner"
	details.visible = false
	details.action_pressed.connect(func() -> void: run("copy_details"))
	box.add_child(details)
	details_label = details.label
	copy_button = details.action_button
	copy_button.tooltip_text = "Copy the details to send to the server's owner"


func _ready() -> void:
	Ui.bleed(get_child(0) as Control)  # the shade reaches under notches
	resized.connect(_fit)
	Ui.scale_changed.connect(func(_s: float) -> void: _refresh_look())
	set_process(false)


func attach(rt: SpaceRuntime) -> void:
	runtime = rt
	rt.failed.connect(func(kind: String, message: String, url: String) -> void: show_problem(kind, message, url))
	rt.state_changed.connect(func(s: SpaceRuntime.State) -> void:
		if s != SpaceRuntime.State.ERROR:
			dismiss())


## Shows `kind` for `url` (SpaceRuntime.failed).
func show_problem(kind: String, message: String, url: String) -> void:
	address = url
	var context := {}
	if kind == "not_found":
		context.suggestion = ErrorCatalog.closest(url, candidates.call())
	info = ErrorCatalog.describe(kind, url, message, context)
	title_label.text = info.title
	text_label.text = info.text
	details_label.text = info.details
	details_button.button_pressed = false
	details.visible = false
	for b in buttons.get_children():
		buttons.remove_child(b)
		b.queue_free()
	for i in info.actions.size():
		var id: String = info.actions[i]
		var b := Button.new()
		b.name = id
		b.text = ErrorCatalog.ACTIONS.get(id, id)
		b.theme_type_variation = &"AccentButton" if i == 0 else &"Button"
		b.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
		b.pressed.connect(run.bind(id))
		buttons.add_child(b)
	_refresh_look()
	_fit()
	_attempt = 0
	_probing = false
	_schedule_retry()
	if not visible:
		Motion.show(self, Motion.Kind.FADE)


func dismiss() -> void:
	set_process(false)
	_probing = false
	retry_label.visible = false
	if visible:
		visible = false


func is_showing() -> bool:
	return visible


## The button with action `id`, or null.
func button(id: String) -> Button:
	return buttons.get_node_or_null(id) as Button


## Runs a button's action.
func run(id: String) -> void:
	match id:
		"retry", "resume":
			_reopen(address)
		"try_https":
			var rest := address.get_slice("://", 1) if "://" in address else address
			_reopen("https://" + rest)
		"open_suggestion":
			if info.get("suggestion", "") != "":
				_reopen(info.suggestion)
		"back":
			if runtime and runtime.history and runtime.history.can_back():
				runtime.back()
			elif runtime and runtime.current_root:
				dismiss()  # the old space is still there
			else:
				home_requested.emit()
		"start_page":
			dismiss()
			home_requested.emit()
		"storage_settings":
			settings_requested.emit("storage")
		"edit_address":
			dismiss()
			edit_address_requested.emit(address)
		"update":
			OS.shell_open(ErrorCatalog.UPDATE_URL)
		"copy_details":
			DisplayServer.clipboard_set(info.get("details", ""))
			Toast.say(self, "Details copied")


func _reopen(to: String) -> void:
	if runtime and to != "":
		runtime.open(to)


func _refresh_look() -> void:
	if info.is_empty():
		return
	var tone := Ui.color(info.tone)
	icon_disc.custom_minimum_size = Vector2.ONE * Ui.dp(DISC_DP)
	icon_disc.tint = Color(Ui.color(&"bg").lerp(tone, 0.16), 1.0)
	icon_disc.fallback_icon = info.icon
	icon_disc.fallback_icon_color = tone
	details_button.icon = Ui.icon(&"chevron-down" if details_button.button_pressed else &"chevron-right", 18)
	var w := minf(Ui.dp(420), maxf(size.x - Ui.dp(48), Ui.dp(200)))
	for c: Control in [title_label, text_label, details]:
		c.custom_minimum_size.x = w


## Buttons side by side when there's room, else stacked full width.
func _fit() -> void:
	buttons.vertical = size.x < Ui.dp(NARROW)
	for b: Control in buttons.get_children():
		b.custom_minimum_size.x = Ui.dp(260) if buttons.vertical else 0.0
	_refresh_look()


# --- automatic retry -------------------------------------------------------

func _schedule_retry() -> void:
	var on: bool = info.get("retry", false) and address != "" and probe.is_valid()
	set_process(on)
	retry_label.visible = on
	if on:
		_wait = BACKOFF[mini(_attempt, BACKOFF.size() - 1)]
		_update_retry_label()


func _process(delta: float) -> void:
	if _probing or not is_processing():
		return
	_wait -= delta
	_update_retry_label()
	if _wait > 0.0:
		return
	_probing = true
	retry_label.text = "Checking…"
	var asked := address
	probe.call(address, func(ok: bool) -> void:
		if not visible or asked != address or not _probing:
			return
		_probing = false
		if ok:
			_reopen(address)
		else:
			_attempt += 1
			_schedule_retry())


func _update_retry_label() -> void:
	retry_label.text = "Trying again in %d s" % ceili(maxf(_wait, 0.0))


## Asks the server's origin for anything at all: any HTTP answer means it's
## reachable again. HTTPRequest runs the request on its own thread.
func _http_probe(to: String, done: Callable) -> void:
	var a := to if "://" in to else "https://" + to
	var origin := a.get_slice("://", 0) + "://" + ErrorCatalog.host_of(a) + "/"
	var req := HTTPRequest.new()
	req.use_threads = true
	req.timeout = 5.0
	add_child(req)
	req.request_completed.connect(func(result: int, _code: int, _h: PackedStringArray, _b: PackedByteArray) -> void:
		req.queue_free()
		done.call(result == HTTPRequest.RESULT_SUCCESS))
	if req.request(origin, PackedStringArray(), HTTPClient.METHOD_HEAD) != OK:
		req.queue_free()
		done.call(false)


func _known_addresses() -> PackedStringArray:
	var out := PackedStringArray()
	if not is_inside_tree():
		return out
	var places := get_tree().root.get_node_or_null(^"Places")
	if places == null:
		return out
	for e: Dictionary in places.bookmarks():
		out.append(e.address)
	for e: Dictionary in places.history(200):
		out.append(e.address)
	return out


func _on_colors_changed() -> void:
	_shade.color = Color(Ui.color(&"bg"), 0.92)
	_refresh_look()
